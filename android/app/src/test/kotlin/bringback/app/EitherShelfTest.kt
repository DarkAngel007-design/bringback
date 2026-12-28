package bringback.app

import bringback.link.Shelf
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class EitherShelfTest {
    private class Memory(private val name: String, private val free: Long, private val isFull: Boolean = false) :
        Shelf {
        override fun create(name: String, mimeType: String): Shelf.Slot {
            if (isFull) throw IOException("No")
            return Slot("${this.name}/$name")
        }

        override fun reopen(place: String): Shelf.Slot? = if (place.startsWith("$name/")) Slot(place) else null

        override fun freeSpace() = free

        private class Slot(override val place: String) : Shelf.Slot {
            override fun size() = 0L

            override fun read() = ByteArrayInputStream(ByteArray(0))

            override fun append() = ByteArrayOutputStream()

            override fun clear() = Unit

            override fun publish() = Unit

            override fun delete() = Unit
        }
    }

    private val usual = Memory("downloads", 1)

    @Test
    fun `without a picked folder everything is as usual`() {
        val shelf = EitherShelf(usual, Memory("picked", 2)) { false }
        assertEquals("downloads/a.jpg", shelf.create("a.jpg", "image/jpeg").place)
        assertEquals(1, shelf.freeSpace())
    }

    @Test
    fun `files go to the picked folder, and what began elsewhere goes on there`() {
        var isPicked = false
        val shelf = EitherShelf(usual, Memory("picked", 2)) { isPicked }
        val early = shelf.create("a.jpg", "image/jpeg").place
        isPicked = true
        assertEquals("picked/b.jpg", shelf.create("b.jpg", "image/jpeg").place)
        assertEquals(2, shelf.freeSpace())
        assertEquals(early, shelf.reopen(early)?.place)
        isPicked = false
        assertEquals("picked/b.jpg", shelf.reopen("picked/b.jpg")?.place)
        assertNull(shelf.reopen("somewhere/else"))
    }

    @Test
    fun `if the picked folder takes nothing, the file is not lost`() {
        val shelf = EitherShelf(usual, Memory("picked", 2, isFull = true)) { true }
        assertEquals("downloads/a.jpg", shelf.create("a.jpg", "image/jpeg").place)
    }

    @Test
    fun `a folder is called what a person calls it`() {
        assertEquals("Movies › Trips", folderName("primary:Movies/Trips"))
        assertEquals("Films", folderName("1A2B-3C4D:Films"))
        assertNull(folderName("primary:"))
    }
}
