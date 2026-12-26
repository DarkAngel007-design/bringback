package bringback.link

import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream

/** Keeps files in a plain folder. Unfinished ones have a name of their own. */
internal class FolderShelf(private val folder: File) : Shelf {
    var free = Long.MAX_VALUE / 2

    /** Pretends that the phone is full after this many bytes. */
    var room = Long.MAX_VALUE

    override fun create(name: String, mimeType: String): Shelf.Slot {
        folder.mkdirs()
        var file = File(folder, name)
        var number = 1
        while (file.exists() || part(file).exists()) file = File(folder, "${number++} $name")
        part(file).createNewFile()
        return Slot(file)
    }

    override fun reopen(place: String): Shelf.Slot? = File(place).takeIf { part(it).exists() }?.let(::Slot)

    override fun freeSpace(): Long = free

    private fun part(file: File) = File(file.parentFile, "${file.name}.part")

    private inner class Slot(private val file: File) : Shelf.Slot {
        private val part = part(file)
        override val place: String get() = file.path

        override fun size(): Long = part.length()

        override fun read(): InputStream = part.inputStream()

        override fun append(): OutputStream = object : FileOutputStream(part, true) {
            override fun write(bytes: ByteArray, offset: Int, length: Int) {
                val fits = minOf(length.toLong(), room - part.length()).toInt()
                super.write(bytes, offset, fits)
                if (fits < length) throw IOException("No space left on device")
            }
        }

        override fun clear() = part.writeBytes(ByteArray(0))

        override fun publish() {
            if (!part.renameTo(file)) throw IOException("Could not rename")
        }

        override fun delete() {
            part.delete()
        }
    }
}
