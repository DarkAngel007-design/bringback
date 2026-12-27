package bringback.link

import java.net.Socket
import java.security.Principal
import java.security.PrivateKey
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLEngine
import javax.net.ssl.SSLSocket
import javax.net.ssl.SSLSocketFactory
import javax.net.ssl.X509ExtendedKeyManager
import javax.net.ssl.X509TrustManager
import okhttp3.ConnectionSpec
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.TlsVersion

/** This phone's permanent key. On a phone, the private half never leaves the Keystore. */
public class PhoneIdentity(internal val certificate: X509Certificate, internal val privateKey: PrivateKey) {
    public val fingerprint: Fingerprint = Fingerprint.of(certificate)
}

/**
 * The TLS settings for every connection to the Mac: TLS 1.3 only, both sides show a certificate, and
 * the Mac's key is the only thing that makes its certificate acceptable. See decision 029.
 */
internal object LinkTls {
    /**
     * Makes a fresh context for every client on purpose. TLS can resume an earlier session without
     * checking the key again, and a shared context would allow that.
     */
    fun client(identity: PhoneIdentity, expecting: Fingerprint): OkHttpClient {
        val trust = OnlyThisKey(expecting)
        val context = SSLContext.getInstance("TLSv1.3")
        context.init(arrayOf(OwnKey(identity)), arrayOf(trust), null)
        return OkHttpClient.Builder()
            .sslSocketFactory(context.socketFactory, trust)
            // The Mac has no name that a certificate could prove. Its key is checked here once more.
            .hostnameVerifier { _, session ->
                session.peerCertificates.firstOrNull()?.let { Fingerprint.of(it) } == expecting
            }
            .connectionSpecs(
                listOf(
                    ConnectionSpec.Builder(ConnectionSpec.RESTRICTED_TLS).tlsVersions(TlsVersion.TLS_1_3).build()
                )
            )
            .protocols(listOf(Protocol.HTTP_1_1))
            .proxy(java.net.Proxy.NO_PROXY)
            .followRedirects(false)
            .followSslRedirects(false)
            .build()
    }

    /** For when the Mac connects to this phone. Also a fresh context for every connection. */
    fun server(identity: PhoneIdentity, expecting: Fingerprint): SSLSocketFactory {
        val context = SSLContext.getInstance("TLSv1.3")
        context.init(arrayOf(OwnKey(identity)), arrayOf(OnlyThisKey(expecting)), null)
        return context.socketFactory
    }

    /** Makes this side the server, and refuses everyone who does not show a certificate. */
    fun demandMac(socket: SSLSocket) {
        socket.useClientMode = false
        socket.needClientAuth = true
        socket.enabledProtocols = arrayOf("TLSv1.3")
    }
}

/** The Mac on the other side does not have the key that we expect. */
internal class WrongDeviceException : CertificateException("The other device has a different key")

/** TLS itself proves that the other side holds the private key. This proves that it is the key we know. */
private class OnlyThisKey(private val expecting: Fingerprint) : X509TrustManager {
    override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) = check(chain)

    override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) = check(chain)

    private fun check(chain: Array<out X509Certificate>?) {
        if (chain?.firstOrNull()?.let { Fingerprint.of(it) } != expecting) throw WrongDeviceException()
    }

    override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
}

/** Always shows this phone's one certificate. */
private class OwnKey(private val identity: PhoneIdentity) : X509ExtendedKeyManager() {
    private val name = "phone"

    override fun chooseClientAlias(types: Array<out String>?, issuers: Array<out Principal>?, socket: Socket?) = name

    override fun chooseEngineClientAlias(
        types: Array<out String>?,
        issuers: Array<out Principal>?,
        engine: SSLEngine?
    ) = name

    override fun getClientAliases(type: String?, issuers: Array<out Principal>?) = arrayOf(name)

    override fun chooseServerAlias(type: String?, issuers: Array<out Principal>?, socket: Socket?) =
        name.takeIf { type == null || type.startsWith("EC") }

    override fun chooseEngineServerAlias(type: String?, issuers: Array<out Principal>?, engine: SSLEngine?) =
        name.takeIf { type == null || type.startsWith("EC") }

    override fun getServerAliases(type: String?, issuers: Array<out Principal>?) = arrayOf(name)

    override fun getCertificateChain(alias: String?) = arrayOf(identity.certificate)

    override fun getPrivateKey(alias: String?) = identity.privateKey
}
