package bringback.link

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class SentTextTest {
    private fun json(text: String, open: Boolean) =
        """{"v":1,"type":"text.send","id":"msg_01HZT","body":{"text":"$text","open":$open}}"""

    @Test
    fun `the shared examples are read as the schema says`() {
        val good = assertNotNull(SentText.read(example("valid/text.send.json")))
        assertTrue(good.opens)
        assertEquals(good, SentText.read(good.message()))
        assertNull(SentText.read(example("invalid/text.send.json")))
    }

    @Test
    fun `calendar entry preserves the date and rejects invalid dates`() {
        val json = json("Fixture event", false)
            .replace("\"open\":false", "\"open\":false,\"calendar_day\":\"2030-01-02\"")
        assertEquals("2030-01-02", SentText.read(json)?.calendarDay)
        assertNull(SentText.read(json.replace("2030-01-02", "2030-02-31")))
    }

    @Test
    fun `only web links open`() {
        for (text in listOf("file:///etc/passwd", "javascript:alert(1)", "tel:123", "https://", "example.com")) {
            assertNull(SentText.read(json(text, true)), text)
            assertNotNull(SentText.read(json(text, false)), text)
            assertNull(SentText.linkIn(text), text)
        }
    }

    @Test
    fun `finds the link that an app shares`() {
        assertEquals("https://a.example/b", SentText.linkIn("Look at this (https://a.example/b).")?.text)
        assertEquals("https://a.example/", SentText.linkIn("  https://a.example/ \n")?.text)
        // Two links, or an article with one in it, are text.
        assertNull(SentText.linkIn("https://a.example https://b.example"))
        assertNull(SentText.linkIn("word ".repeat(80) + "https://a.example"))
    }

    @Test
    fun `length and codes`() {
        assertNull(SentText.of(""))
        assertNotNull(SentText.of("🪃".repeat(SentText.LONGEST)))
        assertNull(SentText.of("a".repeat(SentText.LONGEST + 1)))
        for (code in listOf("482913", "482 913", " 4829\n", "G-482913")) assertTrue(SentText.of(code)!!.isCode, code)
        for (text in listOf("hello", "123", "Room 1204", "+44 20 7946 0958")) {
            assertFalse(SentText.of(text)!!.isCode, text)
        }
    }
}
