package bringback.app

import bringback.app.Sending.State
import bringback.link.FileSender
import bringback.link.FileSource
import bringback.link.PreparedFile
import bringback.link.TransferException
import java.io.ByteArrayInputStream
import java.io.IOException
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeoutOrNull

class SendQueueTest {
    private class Memory(override val name: String, private val size: Int = 1000) : FileSource {
        override val mimeType = null

        override fun open() = ByteArrayInputStream(ByteArray(size))
    }

    private class World : Courier {
        val arrived = mutableListOf<Long>()
        val answers = ArrayDeque<CompletableDeferred<Unit>>()
        var progress: (Long) -> Unit = {}
        var active = 0
        var mostActive = 0

        override suspend fun prepare(source: FileSource): PreparedFile = FileSender.prepare(source)

        override suspend fun send(file: PreparedFile, progress: (Long) -> Unit) {
            this.progress = progress
            active++
            mostActive = maxOf(mostActive, active)
            try {
                answers.removeFirstOrNull()?.await()
            } finally {
                active--
            }
            arrived += file.size
        }

        /** The sizes of the files, and how many were still being sent at that moment. */
        val forgotten = mutableListOf<Pair<Long, Int>>()

        override suspend fun forget(file: PreparedFile) {
            forgotten += file.size to active
        }
    }

    private val world = World()
    private val there = mutableListOf<String>()

    private val scopes = mutableListOf<CoroutineScope>()

    private fun CoroutineScope.queue(): SendQueue {
        val scope = CoroutineScope(coroutineContext + SupervisorJob()).also { scopes += it }
        return SendQueue(scope, world) { there += it.name }
    }

    /** Everything on one thread, as in the app, where the queue lives on the main thread. */
    private fun test(block: suspend CoroutineScope.() -> Unit) = runBlocking {
        try {
            block()
        } finally {
            scopes.forEach { it.cancel() }
        }
    }

    /** Reading a file happens on another thread, so wait for real. */
    private suspend fun SendQueue.until(isRight: (List<Sending>) -> Boolean): List<Sending> {
        withTimeoutOrNull(20.seconds) {
            while (!isRight(files.value)) delay(2.milliseconds)
        } ?: error("never happened: ${files.value}")
        return files.value
    }

    /** Such as a key store that does not answer. */
    @Test
    fun `an unexpected problem fails one file and not the app`() = test {
        val queue = queue()
        world.answers += CompletableDeferred<Unit>().also { it.completeExceptionally(IOException("No key")) }
        queue.add(listOf(Memory("a"), Memory("b")))
        queue.until { files -> files.all { it.isOver } }
        assertIs<State.Failed>(queue.files.value.first().state)
        assertEquals(listOf("b"), there)
    }

    @Test
    fun `files go one after the other and in order`() = test {
        val queue = queue()
        queue.add(listOf(Memory("a", 1), Memory("b", 2)))
        queue.add(listOf(Memory("c", 3)))
        val files = queue.until { list -> list.size == 3 && list.all { it.isOver } }
        assertEquals(listOf("a", "b", "c"), files.map { it.name })
        assertEquals(listOf(1L, 2L, 3L), world.arrived)
        assertEquals(1, world.mostActive)
    }

    @Test
    fun `says once for each file that it is there, and never for one that failed`() = test {
        world.answers += listOf(
            CompletableDeferred(Unit),
            CompletableDeferred<Unit>().apply { completeExceptionally(TransferException.Unreachable()) }
        )
        val queue = queue()
        queue.add(listOf(Memory("a"), Memory("b"), Memory("c")))
        queue.until { list -> list.size == 3 && list.all { it.isOver } }
        assertEquals(listOf("a", "c"), there)
    }

    @Test
    fun `progress is shown once per percent`() = test {
        val hold = CompletableDeferred<Unit>()
        world.answers += hold
        val queue = queue()
        queue.add(listOf(Memory("a", 1000)))
        queue.until { it.single().state == State.Looking && world.active == 1 }
        world.progress(0)
        world.progress(505)
        assertEquals(State.Moving(505, 1000), queue.files.value.single().state)
        world.progress(509)
        assertEquals(State.Moving(505, 1000), queue.files.value.single().state)
        hold.complete(Unit)
        queue.until { it.single().state == State.Done }
    }

    @Test
    fun `one problem does not stop the others`() = test {
        world.answers += CompletableDeferred<Unit>().apply { completeExceptionally(TransferException.Unreachable()) }
        val queue = queue()
        queue.add(listOf(Memory("a"), Memory("b")))
        val (first, second) = queue.until { list -> list.all { it.isOver } }
        assertIs<TransferException.Unreachable>(assertIs<State.Failed>(first.state).problem)
        assertEquals(State.Done, second.state)
    }

    @Test
    fun `finished files make room for new ones`() = test {
        val queue = queue()
        queue.add(listOf(Memory("a")))
        queue.until { it.single().isOver }
        queue.add(listOf(Memory("b")))
        assertEquals(listOf("b"), queue.files.value.map { it.name })
    }

    @Test
    fun `stopping ends the file on its way and forgets the rest`() = test {
        world.answers += CompletableDeferred<Unit>()
        val queue = queue()
        queue.add(listOf(Memory("a"), Memory("b")))
        queue.until { world.active == 1 }
        queue.stop()
        assertTrue(queue.files.value.isEmpty())
        queue.until { world.active == 0 }
        queue.add(listOf(Memory("c", 7)))
        queue.until { list -> list.isNotEmpty() && list.all { it.isOver } }
        assertEquals(listOf(7L), world.arrived)
    }

    @Test
    fun `stopping tells the Mac to forget the half of the file it has, once that is no longer sent`() = test {
        world.answers += listOf(CompletableDeferred(Unit), CompletableDeferred())
        val queue = queue()
        queue.add(listOf(Memory("there", 1), Memory("half", 2), Memory("waiting", 3)))
        queue.until { world.active == 1 && it[1].state == State.Looking }
        queue.stop()
        queue.until { world.forgotten.isNotEmpty() }
        assertEquals(listOf(2L to 0), world.forgotten)
        queue.stop()
        delay(20.milliseconds)
        assertEquals(1, world.forgotten.size)
    }

    @Test
    fun `put away files come back only when something new happens to them`() {
        fun file(id: Long, state: State) = Sending(id, "file $id", state)
        val moving = listOf(file(1, State.Done), file(2, State.Moving(1, 9)))
        assertTrue(moving.isNews(emptySet()))
        val seen = moving.looks()
        assertFalse(moving.isNews(seen))
        // It went on and arrived, as expected.
        assertFalse(listOf(file(1, State.Done), file(2, State.Done)).isNews(seen))
        // It failed, or another file came. The person should know.
        assertTrue(listOf(file(1, State.Done), file(2, State.Failed(TransferException.Unreachable()))).isNews(seen))
        assertTrue((moving + file(3, State.Waiting)).isNews(seen))
        assertFalse(emptyList<Sending>().isNews(seen))
    }

    @Test
    fun `a file that was not sent does not count as progress`() {
        val failed = State.Failed(TransferException.Unreachable())
        val files = listOf(State.Done, failed, State.Moving(1, 2), State.Waiting)
            .mapIndexed { index, state -> Sending(index.toLong(), "file", state) }
        assertEquals(0.375f, files.progress())
        assertEquals(0f, emptyList<Sending>().progress())
    }
}
