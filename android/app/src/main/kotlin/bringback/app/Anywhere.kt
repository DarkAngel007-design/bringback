package bringback.app

import android.content.Context
import android.util.AtomicFile
import android.util.Log
import bringback.link.MacAddress
import computer.iroh.BiStream
import computer.iroh.Connection
import computer.iroh.Endpoint
import computer.iroh.EndpointAddr
import computer.iroh.EndpointId
import computer.iroh.EndpointOptions
import computer.iroh.IrohAndroid
import computer.iroh.IrohException
import computer.iroh.SecretKey
import computer.iroh.presetN0
import java.io.FileNotFoundException
import java.io.IOException
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.security.SecureRandom
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/**
 * The way to the Mac from outside of its Wi-Fi, with iroh. See decision 053.
 *
 * It gives the Mac an address on this phone. Whatever connects there comes out at the Mac's server.
 * What goes through is our own TLS, so nothing here has to be trusted, and another app that finds
 * the address gets no further than any stranger.
 */
class Anywhere(private val context: Context) {
    private class Way(val endpoint: Endpoint, val connection: Connection, val door: ServerSocket, val mac: String) {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val address = MacAddress(HERE, door.localPort)
    }

    private val secretFile = AtomicFile(context.noBackupFilesDir.resolve("anywhere-key"))
    private val macFile = AtomicFile(context.noBackupFilesDir.resolve("anywhere-mac"))
    private val lock = Mutex()
    private var way: Way? = null

    /** Where this phone's own server listens, for what the Mac sends. */
    @Volatile
    var server: Int? = null

    /** The Mac's key in iroh, if the person has turned this on at the Mac. */
    var mac: String?
        get() = macFile.read()?.decodeToString()
        set(value) = if (value == null) macFile.delete() else macFile.write(value.encodeToByteArray())

    /** How the Mac recognises this phone. The key only helps to find it, and opens nothing. */
    fun id(): String {
        prepare()
        return SecretKey.fromBytes(secret()).public().toString()
    }

    private fun secret(): ByteArray = secretFile.read()?.takeIf { it.size == 32 }
        ?: ByteArray(32).also(SecureRandom()::nextBytes).also { secretFile.write(it) }

    /** The address on this phone that leads to the Mac, or null if there is no way right now. */
    suspend fun find(): MacAddress? = lock.withLock {
        val mac = withContext(Dispatchers.IO) { mac } ?: return null
        way?.let { if (it.mac == mac && it.connection.closeReason() == null) return it.address }
        leave()
        withTimeoutOrNull(20.seconds) { open(mac) }.also { way = it }?.address
    }

    private suspend fun open(mac: String): Way? = withContext(Dispatchers.IO) {
        try {
            prepare()
            val endpoint = Endpoint.bind(
                EndpointOptions(preset = presetN0(), secretKey = secret(), alpns = listOf(NAME))
            )
            val connection = try {
                endpoint.connect(EndpointAddr(EndpointId.fromString(mac), null, emptyList()), NAME)
            } catch (error: IrohException) {
                endpoint.close()
                throw error
            }
            Way(endpoint, connection, ServerSocket(0, 8, InetAddress.getByName(HERE)), mac).also(::serve)
        } catch (error: IrohException) {
            Log.i(TAG, "The Mac cannot be reached from here: ${error.javaClass.simpleName}")
            null
        } catch (error: IOException) {
            Log.w(TAG, "Could not open the way to the Mac", error)
            null
        }
    }

    private fun serve(way: Way) {
        way.scope.launch {
            while (true) {
                val socket = try {
                    way.door.accept()
                } catch (_: IOException) {
                    return@launch
                }
                launch { join(socket) { way.connection.openBi() } }
            }
        }
        // The Mac comes through here as well, for example with a file.
        way.scope.launch {
            while (true) {
                val stream = try {
                    way.connection.acceptBi()
                } catch (_: IrohException) {
                    return@launch
                }
                val port = server ?: continue
                launch {
                    val socket = try {
                        Socket(HERE, port)
                    } catch (_: IOException) {
                        return@launch
                    }
                    join(socket) { stream }
                }
            }
        }
    }

    /** Passes everything on in both directions, until both sides have finished. */
    private suspend fun join(socket: Socket, open: suspend () -> BiStream) = socket.use {
        try {
            val stream = open()
            coroutineScope {
                launch {
                    val piece = ByteArray(PIECE)
                    while (true) {
                        val count = socket.getInputStream().read(piece)
                        if (count < 0) break
                        stream.send().writeAll(piece.copyOf(count))
                    }
                    stream.send().finish()
                }
                launch {
                    while (true) {
                        val data = stream.recv().read(PIECE.toUInt())
                        if (data.isEmpty()) break
                        socket.getOutputStream().write(data)
                    }
                    socket.shutdownOutput()
                }
            }
        } catch (_: IrohException) {
            // The way broke. Whoever sends starts again.
        } catch (_: IOException) {
            // One side hung up.
        }
    }

    /** The phone went from Wi-Fi to mobile data, or back. */
    suspend fun networkChanged() {
        way?.endpoint?.networkChange()
    }

    /** At home it is not needed, and would only cost battery. */
    suspend fun close() = lock.withLock { leave() }

    private suspend fun leave() {
        val old = way ?: return
        way = null
        withContext(Dispatchers.IO) {
            old.scope.cancel()
            old.door.close()
            try {
                old.connection.close(0, ByteArray(0))
                old.endpoint.close()
            } catch (_: IrohException) {
                // It was gone already.
            }
        }
    }

    /** The next Mac gets another key. */
    fun forget() {
        mac = null
        secretFile.delete()
    }

    private fun prepare() = IrohAndroid.installAndroidContext(context.applicationContext)

    private fun AtomicFile.read(): ByteArray? = try {
        readFully()
    } catch (_: FileNotFoundException) {
        null
    }

    private fun AtomicFile.write(bytes: ByteArray) {
        val stream = startWrite()
        try {
            stream.write(bytes)
            finishWrite(stream)
        } catch (error: IOException) {
            failWrite(stream)
            Log.w(TAG, "Could not save ${baseFile.name}", error)
        }
    }

    companion object {
        private const val TAG = "Anywhere"
        private const val PIECE = 65_536
        private val NAME = "bringback/1".encodeToByteArray()

        /** Our own end of the way, on this phone. */
        const val HERE = "127.0.0.1"
    }
}

/** Whether this address leads through [Anywhere]. */
val MacAddress.isFar: Boolean get() = host == Anywhere.HERE
