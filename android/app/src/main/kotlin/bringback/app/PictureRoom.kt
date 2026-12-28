package bringback.app

import android.media.MediaCodecList
import android.media.MediaFormat

/** The most pixels that a picture may have, so that this phone can draw it sixty times a second. */
data class PictureRoom(val width: Int, val height: Int) {
    companion object {
        /**
         * What to ask the Mac for, the sharpest first. If a phone cannot do what it promises, the next one is tried.
         * [canDraw] says whether its video chip takes a size.
         */
        fun all(canDraw: (Int, Int) -> Boolean = ::chipCanDraw): List<PictureRoom> {
            // A 4K screen, and the higher one of a MacBook. In a square, only the longer side counts.
            fun square(side: Int, vararg sizes: Pair<Int, Int>) =
                PictureRoom(side, side).takeIf { sizes.all { (width, height) -> canDraw(width, height) } }
            val sharp = square(3840, 3840 to 2160, 3456 to 2234) ?: square(3200, 3200 to 1800, 3200 to 2134)
                ?: square(2400, 2400 to 1350, 2400 to 1600)
            // The limit of many phones. An earlier Mac app looks only at the longer side, and so the next one is less.
            return listOfNotNull(sharp, PictureRoom(1920, 1088), PictureRoom(1600, 1088), PictureRoom(1280, 720))
        }

        /** The same shape as this screen, and as large as [canDraw] allows. */
        fun of(width: Int, height: Int, canDraw: (Int, Int) -> Boolean = ::chipCanDraw): PictureRoom {
            val longest = maxOf(width, height)
            val sides = listOf(longest, 2400, 1920, 1600, 1280).filter { it <= longest }
            fun shrunk(side: Int) = PictureRoom(width * side / longest / 4 * 4, height * side / longest / 4 * 4)
            return sides.map(::shrunk).firstOrNull { canDraw(it.width, it.height) } ?: shrunk(sides.last())
        }

        /** Phones also draw in software, which promises a lot and is far too slow. */
        private fun chipCanDraw(width: Int, height: Int): Boolean {
            val able = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
                .filter { !it.isEncoder && MediaFormat.MIMETYPE_VIDEO_AVC in it.supportedTypes }
            return able.filter { it.isHardwareAccelerated }.ifEmpty { able }.any {
                it.getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_AVC).videoCapabilities
                    ?.areSizeAndRateSupported(width, height, 60.0) == true
            }
        }
    }
}
