package bringback.link

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNull
import kotlinx.serialization.SerializationException

class FileMessagesTest {
    private fun example(path: String) = File(System.getProperty("examples"), path).readText()

    @Test
    fun `offers fit the shared example`() {
        val shared = strictJson.decodeFromString<FileOffer.Message>(example("valid/file.offer.json"))
        val mine = strictJson.decodeFromString<FileOffer.Message>(shared.body.message())
        assertEquals(shared.copy(id = mine.id), mine)
        assertEquals(false, "job_id" in shared.body.message())
        assertFailsWith<SerializationException> { strictJson.decodeFromString<FileOffer.Message>("""{"v":1}""") }
    }

    @Test
    fun `answers are read as strictly as the schema says`() {
        assertEquals(FileReply.Send(1_048_576), FileReply.read(example("valid/file.reply.json")))
        assertEquals(FileReply.Done, FileReply.read("""{"v":1,"state":"done"}"""))
        assertNull(FileReply.read(example("invalid/file.reply.json")))
        for (bad in listOf(
            """{"v":1,"state":"send"}""",
            """{"v":1,"state":"send","offset":-1}""",
            """{"v":2,"state":"done"}"""
        )) {
            assertNull(FileReply.read(bad), bad)
        }
    }
}
