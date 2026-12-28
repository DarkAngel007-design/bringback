package bringback.app

import java.net.Inet4Address
import java.net.InetAddress
import java.net.NetworkInterface
import java.net.SocketException

/** An address of this phone, and how many of its bits name the network. */
data class OwnAddress(val address: InetAddress, val bits: Int)

/** Whether [host] is in one of the networks that this phone is part of, also as their hotspot. */
fun isNextTo(host: String, own: List<OwnAddress> = ownAddresses()): Boolean {
    // Never looks up a name.
    if (!host.matches(Regex("""\d{1,3}(\.\d{1,3}){3}"""))) return false
    val other = InetAddress.getByName(host).number()
    return own.any { (address, bits) ->
        address is Inet4Address &&
            !address.isLoopbackAddress &&
            bits in 8..30 &&
            (address.number() xor other) ushr (32 - bits) == 0L
    }
}

private fun InetAddress.number() = address.fold(0L) { number, byte -> (number shl 8) or (byte.toLong() and 0xff) }

private fun ownAddresses(): List<OwnAddress> = try {
    NetworkInterface.getNetworkInterfaces().asSequence().filter { it.isUp && !it.isPointToPoint }
        .flatMap { it.interfaceAddresses }
        .mapNotNull { own -> own.address?.let { OwnAddress(it, own.networkPrefixLength.toInt()) } }.toList()
} catch (_: SocketException) {
    emptyList()
}
