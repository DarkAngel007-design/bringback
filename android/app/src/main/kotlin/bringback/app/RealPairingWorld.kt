package bringback.app

import android.content.Context
import android.os.Build
import android.provider.Settings
import bringback.link.PairingClient
import bringback.link.PairingOffer
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Pairs over the real network, with the key in the Keystore. */
class RealPairingWorld(private val context: Context) : PairingWorld {
    private val store = context.bringback.pairedMac

    override val partings = context.bringback.partings

    override suspend fun load(): PairedMac? = withContext(Dispatchers.IO) { store.load() }

    override suspend fun save(mac: PairedMac) = withContext(Dispatchers.IO) {
        store.save(mac)
        ConnectionService.start(context)
    }

    override suspend fun forget() = withContext(Dispatchers.IO) {
        // While the line is still open. If the Mac is away, it has to be unpaired there as well.
        context.bringback.line?.sayUnpaired()
        context.bringback.forgetMac()
    }

    override suspend fun start(offer: PairingOffer): PairingWorld.Attempt {
        val client = withContext(Dispatchers.IO) { PairingClient(KeystoreIdentity.load(), deviceName()) }
        val attempt = client.start(offer)
        return object : PairingWorld.Attempt {
            override val code = attempt.code
            override val mac = PairedMac(offer.mac, attempt.host)

            override suspend fun waitForMac() = client.wait(attempt)
        }
    }

    /** The name the person gave this phone, or the model. */
    private fun deviceName(): String =
        Settings.Global.getString(context.contentResolver, Settings.Global.DEVICE_NAME) ?: Build.MODEL
}
