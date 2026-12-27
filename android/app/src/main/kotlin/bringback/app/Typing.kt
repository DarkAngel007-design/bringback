package bringback.app

import bringback.link.ControlInput

/** Always at the start of the text field, so that deleting is noticed even if nothing else is there. */
const val START = "\u200B"

/**
 * What to press on the Mac so that [before] becomes [after]. Keyboards on a phone replace whole words, and
 * the Mac knows only keys.
 */
fun typed(before: String, after: String): List<ControlInput> {
    val same = before.commonPrefixWith(after).length
    val gone = before.substring(same)
    return buildList {
        repeat(gone.codePointCount(0, gone.length)) { add(ControlInput.KeyPress(ControlInput.Key.DELETE)) }
        after.substring(same).replace(START, "").split('\n').forEachIndexed { index, line ->
            if (index > 0) add(ControlInput.KeyPress(ControlInput.Key.RETURN))
            // More than this at once comes only from pasting.
            line.chunked(LONGEST).forEach { add(ControlInput.Text(it)) }
        }
    }
}

private const val LONGEST = 250
