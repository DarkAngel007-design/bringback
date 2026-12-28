package bringback.link

import java.io.IOException
import java.util.Base64
import java.util.UUID
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runInterruptible
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import okhttp3.HttpUrl
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

/** What is open on the Mac, for large buttons. It needs the token of an open control for everything. */
public class Desk(identity: PhoneIdentity, mac: Fingerprint) {
    public class App(
        public val id: Int,
        public val name: String,
        public val isFront: Boolean,
        public val icon: ByteArray?
    )

    /** Something in a menu. With [items], it opens more. */
    public data class Item(
        val title: String,
        val path: List<Int>,
        val isEnabled: Boolean,
        /** As the Mac shows them, such as ⇧⌘S. */
        val keys: String?,
        val isChecked: Boolean,
        val items: List<Item>?
    )

    /** The menus of [app]. */
    public data class Menus(val app: String, val items: List<Item>)

    private val client = LinkTls.client(identity, mac).newBuilder()
        .connectTimeout(4, TimeUnit.SECONDS)
        .readTimeout(8, TimeUnit.SECONDS)
        .build()

    /** The name of the app in front, and all that are open. Null if the Mac does not answer. */
    public suspend fun apps(address: MacAddress, token: String): Pair<String, List<App>>? {
        val state = ask(address, token, "apps") ?: return null
        val apps = state.apps.orEmpty().map { app ->
            App(app.id, app.name, app.front, app.icon?.let { decoded(it) })
        }
        return state.app to apps
    }

    public suspend fun menus(address: MacAddress, token: String): Menus? =
        ask(address, token, "menus")?.let { state -> Menus(state.app, state.menus.orEmpty().map(ItemBody::item)) }

    /** Brings it to the front. */
    public suspend fun open(address: MacAddress, token: String, app: App): Boolean =
        send(address, token, json.encodeToString(Message(1, "desk.do", newId(), OpenBody(app.id)))) != null

    /** Returns false if something else is at that place by now, or if the Mac does not answer. */
    public suspend fun choose(address: MacAddress, token: String, item: Item): Boolean =
        send(address, token, json.encodeToString(Message(1, "desk.do", newId(), ChooseBody(item.path, item.title)))) !=
            null

    /** A part of a display in shares, from its top left corner. */
    @Serializable
    public data class Area(val x: Float, val y: Float, val width: Float, val height: Float)

    /**
     * Lets the Mac take a picture of [area], or of everything on that [display]. It arrives here like every other
     * file. Returns false if the Mac may not do that, is too old for it, or does not answer.
     */
    public suspend fun snip(address: MacAddress, token: String, display: Int, area: Area?): Boolean =
        send(address, token, json.encodeToString(Message(1, "snip.take", newId(), SnipBody(display, area))), "snip") !=
            null

    private suspend fun ask(address: MacAddress, token: String, want: String): StateBody? {
        val answer = send(address, token, json.encodeToString(Message(1, "desk.ask", newId(), AskBody(want))))
        return try {
            answer?.let {
                strictJson.decodeFromString<Message<StateBody>>(it)
            }?.takeIf { it.type == "desk.state" }?.body
        } catch (_: IllegalArgumentException) {
            null
        }
    }

    private suspend fun send(address: MacAddress, token: String, message: String, path: String = "desk"): String? {
        val url = HttpUrl.Builder().scheme("https").host(address.host).port(address.port).addPathSegments("v1/$path")
        val request = Request.Builder().url(url.build()).header("Control-Token", token)
            .post(message.toRequestBody(jsonType)).build()
        return try {
            runInterruptible(Dispatchers.IO) {
                client.newCall(request).execute().use { response ->
                    val source = response.body.source()
                    // A screen full of pictures of apps stays far below this.
                    source.request(LONGEST + 1)
                    if (!response.isSuccessful || source.buffer.size > LONGEST) null else source.buffer.readUtf8()
                }
            }
        } catch (_: IOException) {
            null
        }
    }

    private fun decoded(icon: String): ByteArray? = try {
        Base64.getDecoder().decode(icon)
    } catch (_: IllegalArgumentException) {
        null
    }

    private fun newId() = "msg_${UUID.randomUUID()}"

    @Serializable
    private data class Message<T>(val v: Int, val type: String, val id: String, val body: T)

    @Serializable
    private data class AskBody(val want: String)

    @Serializable
    private data class OpenBody(val app: Int)

    @Serializable
    private data class ChooseBody(val path: List<Int>, val title: String)

    @Serializable
    private data class SnipBody(val display: Int, val area: Area?)

    @Serializable
    private data class StateBody(val app: String, val apps: List<AppBody>? = null, val menus: List<ItemBody>? = null)

    @Serializable
    private data class AppBody(val id: Int, val name: String, val front: Boolean, val icon: String? = null)

    @Serializable
    private data class ItemBody(
        val title: String,
        val path: List<Int>,
        val enabled: Boolean,
        val keys: String? = null,
        val checked: Boolean = false,
        val items: List<ItemBody>? = null
    ) {
        fun item(): Item = Item(title, path, enabled, keys, checked, items?.map(ItemBody::item))
    }

    private companion object {
        const val LONGEST = 4_194_304L
    }
}
