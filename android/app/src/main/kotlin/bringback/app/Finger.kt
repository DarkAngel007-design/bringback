package bringback.app

import kotlin.math.hypot

/**
 * One finger that somebody else moves. Android takes its way in pieces, one after the other, and tells when
 * each is done. Whatever comes meanwhile is put together into the next piece.
 *
 * [draw] gets a piece: from, to, how long in milliseconds, whether it is the first, and whether the finger stays
 * down afterwards. It returns false if Android does not take it.
 */
class Finger(private val now: () -> Long, private val draw: (Piece) -> Boolean) {
    data class Point(val x: Float, val y: Float)

    data class Piece(val from: Point, val to: Point, val millis: Long, val isFirst: Boolean, val staysDown: Boolean)

    private sealed interface Step {
        val at: Point

        data class Down(override val at: Point) : Step

        data class Move(override val at: Point) : Step

        data class Up(override val at: Point) : Step
    }

    private val waiting = ArrayDeque<Step>()
    private var at: Point? = null
    private var isBusy = false
    private var last = 0L

    fun down(point: Point) = add(Step.Down(point))

    fun move(point: Point) {
        // Only the newest place counts while Android is still busy.
        if (waiting.lastOrNull() is Step.Move) waiting.removeLast()
        add(Step.Move(point))
    }

    fun up(point: Point) {
        if (waiting.lastOrNull() is Step.Move) waiting.removeLast()
        add(Step.Up(point))
    }

    private fun add(step: Step) {
        waiting += step
        next()
    }

    /** Call when Android is done with a piece. */
    fun done() {
        isBusy = false
        next()
    }

    /** Call when Android has thrown the finger away, for example because the person touched the screen. */
    fun lost() {
        isBusy = false
        at = null
        waiting.clear()
    }

    private fun next() {
        if (isBusy) return
        val step = waiting.removeFirstOrNull() ?: return
        val before = at
        val time = now()
        val piece = when (step) {
            // The one before was never lifted, so it is lifted now, and this one comes after.
            is Step.Down -> if (before != null) {
                waiting.addFirst(step)
                Piece(before, before, SHORTEST, isFirst = false, staysDown = false)
            } else {
                Piece(step.at, step.at, SHORTEST, isFirst = true, staysDown = true)
            }
            // Without a finger on the glass there is nothing to move.
            is Step.Move, is Step.Up -> when {
                before == null -> return next()
                // Android throws the finger away for a movement that goes nowhere.
                step is Step.Move && before.isAt(step.at) -> return next()
                else -> before.to(step, time)
            }
        }
        last = time
        at = piece.to.takeIf { piece.staysDown }
        isBusy = draw(piece)
        if (!isBusy) lost()
    }

    /** As long as it took on the Mac, so that a quick finger flings and a slow one does not. */
    private fun Point.to(step: Step, time: Long): Piece {
        val millis = if (isAt(step.at)) SHORTEST else (time - last).coerceIn(SHORTEST, LONGEST)
        return Piece(this, step.at, millis, isFirst = false, staysDown = step is Step.Move)
    }

    private fun Point.isAt(other: Point) = hypot(other.x - x, other.y - y) < 1f

    private companion object {
        const val SHORTEST = 8L
        const val LONGEST = 24L
    }
}
