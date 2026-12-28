package bringback.link

import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.security.MessageDigest
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException

/** Where files from the Mac are kept. On a phone, this is the folder for downloads. */
public interface Shelf {
    /** Makes room for a new file, which nobody sees before it is complete. */
    @Throws(IOException::class)
    public fun create(name: String, mimeType: String): Slot

    /** Finds an unfinished file again after a restart, or null if it is gone. */
    public fun reopen(place: String): Slot?

    public fun freeSpace(): Long

    public interface Slot {
        /** Says where this is, so that [reopen] finds it. */
        public val place: String

        @Throws(IOException::class)
        public fun size(): Long

        @Throws(IOException::class)
        public fun read(): InputStream

        /** Writes at the end of what is there. */
        @Throws(IOException::class)
        public fun append(): OutputStream

        /** Throws away what is there, to start again. */
        @Throws(IOException::class)
        public fun clear()

        /** The file is complete and checked. Now everyone may see it. */
        @Throws(IOException::class)
        public fun publish()

        public fun delete()
    }
}

/** What to tell the person about a file on its way in. */
public sealed interface Arrival {
    public val id: String

    /** [progress] goes from 0 to 1, and is reported at most once per percent. */
    public data class Coming(override val id: String, val name: String, val progress: Float) : Arrival

    public data class Saved(override val id: String, val name: String, val mimeType: String, val place: String) :
        Arrival

    /** It stopped. The Mac usually comes back and continues. */
    public data class Stopped(override val id: String) : Arrival
}

/**
 * Takes files from the paired Mac, of any type and any size. It works like the Mac's own receiver, see
 * decision 033: an offer says what comes, the answer says from which byte on, and the bytes follow.
 *
 * [notes] is a private folder that remembers unfinished files, so they can continue after a restart.
 */
public class FileReceiver(
    private val notes: File,
    private val shelf: Shelf,
    /** Gets every problem that the person only sees in simpler words. Never a name or content. */
    private val log: (String, Throwable) -> Unit = { _, _ -> },
    private val report: (Arrival) -> Unit
) {
    @Serializable
    private data class Note(val offer: FileOffer, val place: String)

    /** A file that is arriving. Everything in it belongs to whoever holds its lock. */
    private class Coming(val offer: FileOffer, val slot: Shelf.Slot) {
        var received = 0L
        var hash: MessageDigest = MessageDigest.getInstance("SHA-256")

        /** Goes up when the Mac comes back on a new connection. The older one then has to stop. */
        @Volatile
        var turn = 0

        @Volatile
        var hangUp: () -> Unit = {}

        /** True while a piece is only half written, for example because the phone is full. */
        var isTorn = false

        /** It was cancelled, and there is no place for its bytes any more. */
        var isGone = false

        fun takeOver(): Int {
            val mine = ++turn
            // The older connection may be broken without knowing it. Do not wait for that.
            hangUp()
            return mine
        }
    }

    private val arriving = mutableMapOf<String, Coming>()

    init {
        notes.mkdirs()
        tidy()
    }

    internal fun answer(request: PhoneRequest): PhoneReply = when {
        request.method == "GET" && request.path == "/v1/hello" -> PhoneReply(200, """{"v":1}""")
        request.method == "POST" && request.path == "/v1/files" ->
            (request.shortBody()?.let(FileOffer::read)?.let(::consider) ?: badRequest).http()
        request.method == "PUT" && request.path.startsWith(UPLOAD) -> {
            val offset = request.headers["upload-offset"]?.toLongOrNull()
            if (offset == null) {
                badRequest.http()
            } else {
                take(request.path.removePrefix(UPLOAD), offset, request)?.http() ?: PhoneReply(404, "{}")
            }
        }
        request.method == "DELETE" && request.path.startsWith(UPLOAD) ->
            if (forget(request.path.removePrefix(UPLOAD))) PhoneReply(200, """{"v":1}""") else PhoneReply(404, "{}")
        else -> PhoneReply(404, "{}")
    }

    /** The person has cancelled on the Mac, so what arrived is of no use. A finished file is never touched. */
    private fun forget(id: String): Boolean {
        if (!FileOffer.isId(id, "file_")) return false
        val coming = synchronized(arriving) { arriving.remove(id) }
        // The older connection holds the lock below until it has stopped.
        coming?.takeOver()
        return synchronized(coming ?: this) {
            try {
                val note = readNote(id, OFFER) ?: return false
                (coming?.slot ?: shelf.reopen(note.place))?.delete()
                coming?.isGone = true
                note(id, OFFER).delete()
            } catch (error: IOException) {
                log("Could not remove a cancelled file", error)
                return false
            }
            report(Arrival.Stopped(id))
            true
        }
    }

    private fun PhoneRequest.shortBody(): String? {
        val text = body.readNBytesOf(LONGEST_OFFER + 1)
        return if (text.size > LONGEST_OFFER) null else text.decodeToString()
    }

    /** Decides whether to take a file, and from which byte. */
    private fun consider(offer: FileOffer): FileReply {
        val coming = try {
            synchronized(arriving) {
                val done = readNote(offer.id, DONE)
                if (done != null) return if (done.offer == offer) FileReply.Done else badRequest
                arriving[offer.id] ?: open(offer)?.also { arriving[offer.id] = it }
            }
        } catch (error: IOException) {
            log("Could not prepare for a file", error)
            return couldNotSave
        }
        if (coming == null || coming.offer != offer) return badRequest
        coming.takeOver()
        return synchronized(coming) {
            // An empty file always fits, and so does one that has fully arrived.
            if (offer.size > coming.received && coming.missing() > 0) {
                diskFull(coming.missing())
            } else {
                FileReply.Send(coming.received)
            }
        }
    }

    /** How much more free space the rest of the file needs. */
    private fun Coming.missing() = offer.size - received + RESERVE - shelf.freeSpace()

    /** Null if the same ID already stands for another file. */
    private fun open(offer: FileOffer): Coming? {
        val earlier = readNote(offer.id, OFFER)
        if (earlier != null && earlier.offer != offer) return null
        val slot = earlier?.let { shelf.reopen(it.place) }
            ?: shelf.create(FileOffer.cleanName(offer.name), offer.mimeType).also { writeNote(Note(offer, it.place)) }
        val coming = Coming(offer, slot)
        // After a restart, read back what is there, because the check at the end covers all of it.
        if (slot.size() > offer.size) slot.clear()
        slot.read().use { stream ->
            val piece = ByteArray(PIECE)
            while (true) {
                val count = stream.read(piece)
                if (count < 0) break
                coming.hash.update(piece, 0, count)
                coming.received += count
            }
        }
        return coming
    }

    /** Takes the bytes. Null means that the file was never offered. */
    private fun take(id: String, offset: Long, request: PhoneRequest): FileReply? {
        val coming = synchronized(arriving) { arriving[id] } ?: return null
        val turn = coming.takeOver()
        return synchronized(coming) {
            if (coming.isGone) return null
            if (offset != coming.received) return FileReply.Send(coming.received)
            coming.hangUp = request.hangUp
            try {
                write(coming, turn, request.body)
                if (coming.received < coming.offer.size) FileReply.Send(coming.received) else finish(coming)
            } catch (_: TooLong) {
                report(Arrival.Stopped(id))
                badRequest
            } catch (error: IOException) {
                log("A file stopped arriving", error)
                // What is half written has to be read back before it can go on.
                if (coming.isTorn) synchronized(arriving) { arriving.remove(id) }
                // The Mac may have come back on a new connection, which reports from now on.
                if (coming.turn == turn) report(Arrival.Stopped(id))
                if (coming.isTorn && coming.missing() > 0) {
                    diskFull(coming.missing())
                } else {
                    // Usually the connection was lost. What arrived is kept, and the Mac continues.
                    FileReply.Send(coming.received)
                }
            } finally {
                coming.hangUp = {}
            }
        }
    }

    private class TooLong : IOException()

    private fun write(coming: Coming, turn: Int, body: InputStream) {
        val offer = coming.offer
        val piece = ByteArray(PIECE)
        var percent = -1
        coming.slot.append().use { file ->
            while (true) {
                val count = body.read(piece)
                if (count < 0) return
                if (coming.turn != turn) throw IOException("Another connection goes on with this file")
                if (coming.received + count > offer.size) throw TooLong()
                coming.isTorn = true
                file.write(piece, 0, count)
                coming.hash.update(piece, 0, count)
                coming.received += count
                coming.isTorn = false
                val reached = (coming.received * 100 / offer.size).toInt()
                if (reached > percent) {
                    percent = reached
                    report(Arrival.Coming(offer.id, FileOffer.cleanName(offer.name), reached / 100f))
                }
            }
        }
    }

    private fun finish(coming: Coming): FileReply {
        val offer = coming.offer
        if (coming.hash.digest().toHexString() != offer.sha256) {
            coming.slot.clear()
            coming.received = 0
            return FileReply.Send(0)
        }
        try {
            coming.slot.publish()
        } catch (error: IOException) {
            log("Could not finish a file", error)
            // `digest` has emptied the hash, so the next try has to read the file again.
            synchronized(arriving) { arriving.remove(offer.id) }
            report(Arrival.Stopped(offer.id))
            return couldNotSave
        }
        // If our answer gets lost, the Mac asks again, and must not end up sending a second copy.
        note(offer.id, OFFER).renameTo(note(offer.id, DONE))
        synchronized(arriving) { arriving.remove(offer.id) }
        report(Arrival.Saved(offer.id, FileOffer.cleanName(offer.name), offer.mimeType, coming.slot.place))
        return FileReply.Done
    }

    // The ID is safe as a file name, because an offer allows only letters, digits, - and _ in it.
    private fun note(id: String, kind: String) = File(notes, "$id.$kind")

    private fun readNote(id: String, kind: String): Note? {
        val file = note(id, kind)
        if (!file.exists()) return null
        return try {
            strictJson.decodeFromString<Note>(file.readText())
        } catch (error: SerializationException) {
            throw IOException(error)
        }
    }

    private fun writeNote(note: Note) {
        val file = note(note.offer.id, OFFER)
        val draft = File(notes, "${file.name}.draft")
        draft.writeText(strictJson.encodeToString(note))
        if (!draft.renameTo(file)) throw IOException("Could not remember the file")
    }

    /** Removes what stopped arriving long ago. */
    private fun tidy() {
        val old = System.currentTimeMillis() - KEEP
        for (file in notes.listFiles().orEmpty().filter { it.lastModified() < old }) {
            val id = file.name.substringBefore('.')
            if (file.name ==
                "$id.$OFFER"
            ) {
                runCatching { readNote(id, OFFER) }.getOrNull()?.let { shelf.reopen(it.place)?.delete() }
            }
            file.delete()
        }
    }

    private companion object {
        const val UPLOAD = "/v1/files/"
        const val OFFER = "offer"
        const val DONE = "done"
        const val PIECE = 262_144
        const val LONGEST_OFFER = 16_384

        /** Left free, so a large file does not fill the phone to the last byte. */
        const val RESERVE = 100_000_000L
        const val KEEP = 7 * 24 * 60 * 60 * 1000L

        // These end up on the Mac's screen, so they are written for the person there.
        val badRequest = FileReply.Refused(
            "The phone did not understand this file.",
            "Update Bringback on both devices, then try again."
        )
        val couldNotSave = FileReply.Refused(
            "The phone could not save the file.",
            "Restart the phone, then send it again."
        )

        fun diskFull(missing: Long) = FileReply.Refused(
            "The phone is too full for this file. ${maxOf(1, missing / 1_000_000)} MB more is needed.",
            "Free up some space on the phone, then send it again. It continues where it stopped."
        )
    }
}

/** Like `readNBytes`, which older versions of Android do not have. */
internal fun InputStream.readNBytesOf(most: Int): ByteArray {
    val bytes = ByteArray(most)
    var count = 0
    while (count < most) {
        val more = read(bytes, count, most - count)
        if (more < 0) break
        count += more
    }
    return bytes.copyOf(count)
}
