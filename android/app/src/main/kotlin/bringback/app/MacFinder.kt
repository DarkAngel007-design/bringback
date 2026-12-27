package bringback.app

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Build
import bringback.link.Fingerprint
import bringback.link.MacAddress
import bringback.link.MacQuestion
import java.net.Inet4Address
import java.net.InetAddress
import java.util.concurrent.Executor
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.merge
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Finds the paired Mac on the Wi-Fi. See decisions 034, 035 and 046.
 *
 * Anyone can announce anything, so this is only a hint about where to connect. The secure link then
 * checks the Mac's whole key.
 */
class MacFinder(context: Context) {
    private val network = context.getSystemService(NsdManager::class.java)

    /**
     * Where the Mac is now, or null if it does not show up in time.
     *
     * Asks [lastHost] directly, and at the same time everyone. On some networks only the first works, and
     * after the Mac got a new address only the second. Without [isThorough], it only asks once.
     */
    suspend fun find(mac: Fingerprint, lastHost: String, isThorough: Boolean = true): MacAddress? {
        debugAddress?.let { return it.takeIf { debugAddress != nowhere } }
        MacQuestion.ask(lastHost, mac)?.let { return it }
        if (!isThorough) return null
        return withTimeoutOrNull(12.seconds) {
            merge(
                announcements(mac.toString().take(HINT_LENGTH)),
                // It may wake up while we look.
                flow {
                    while (true) {
                        delay(1.seconds)
                        MacQuestion.ask(lastHost, mac)?.let { emit(it) }
                    }
                }
            ).first()
        }
    }

    private fun announcements(hint: String) = callbackFlow {
        val stops = mutableListOf<() -> Unit>()

        fun check(service: NsdServiceInfo) {
            val id = service.attributes["id"]?.decodeToString()
            val address = usable(service)
            if (id == hint && address != null) trySend(MacAddress(address, service.port))
        }

        fun resolve(service: NsdServiceInfo) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                val callback = object : NsdManager.ServiceInfoCallback {
                    override fun onServiceUpdated(info: NsdServiceInfo) = check(info)

                    override fun onServiceLost() = Unit

                    override fun onServiceInfoCallbackRegistrationFailed(errorCode: Int) = Unit

                    override fun onServiceInfoCallbackUnregistered() = Unit
                }
                network.registerServiceInfoCallback(service, here, callback)
                stops += { network.unregisterServiceInfoCallback(callback) }
            } else {
                @Suppress("DEPRECATION")
                network.resolveService(
                    service,
                    object : NsdManager.ResolveListener {
                        override fun onServiceResolved(info: NsdServiceInfo) = check(info)

                        override fun onResolveFailed(info: NsdServiceInfo, errorCode: Int) = Unit
                    }
                )
            }
        }

        val listener = object : NsdManager.DiscoveryListener {
            // Only look closer at Macs. The name is `mac-` and the first digits of the key.
            override fun onServiceFound(service: NsdServiceInfo) {
                if (service.serviceName.startsWith("mac-${hint.take(6)}")) synchronized(stops) { resolve(service) }
            }

            override fun onServiceLost(service: NsdServiceInfo) = Unit

            override fun onDiscoveryStarted(serviceType: String) = Unit

            override fun onDiscoveryStopped(serviceType: String) = Unit

            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) = Unit

            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) = Unit
        }
        network.discoverServices(SERVICE, NsdManager.PROTOCOL_DNS_SD, listener)
        awaitClose {
            synchronized(stops) { stops.forEach(::quietly) }
            quietly { network.stopServiceDiscovery(listener) }
        }
    }

    /** Android throws if something had already ended by itself, which is just what we want here. */
    private fun quietly(stop: () -> Unit) = try {
        stop()
    } catch (_: IllegalArgumentException) {
        // It was not running any more.
    }

    /** IPv4 first, because an IPv6 address on the local link does not work without naming the network. */
    private fun usable(service: NsdServiceInfo): String? {
        val all: List<InetAddress> = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            service.hostAddresses
        } else {
            @Suppress("DEPRECATION")
            listOfNotNull(service.host)
        }
        return (all.firstOrNull { it is Inet4Address } ?: all.firstOrNull { !it.isLinkLocalAddress })?.hostAddress
    }

    companion object {
        private const val SERVICE = "_bringback._tcp"
        private const val HINT_LENGTH = 16
        private val here = Executor(Runnable::run)

        /** A virtual phone cannot see the Mac's announcements. Only a debug build ever sets this. */
        var debugAddress: MacAddress? = null

        /** As if the Mac were not on this Wi-Fi. */
        val nowhere = MacAddress("", 0)
    }
}
