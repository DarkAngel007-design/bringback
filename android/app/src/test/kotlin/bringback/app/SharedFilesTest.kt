package bringback.app

import java.time.ZoneOffset
import java.time.ZonedDateTime
import kotlin.test.Test
import kotlin.test.assertEquals

class SharedFilesTest {
    private val taken = ZonedDateTime.of(2026, 12, 26, 9, 5, 7, 0, ZoneOffset.UTC)

    @Test
    fun `a photo that only has a number is named by its date`() {
        assertEquals("Photo 2026-12-26 at 09.05.07.jpg", nameByDate("1000012345.jpg", "image/jpeg", taken))
        assertEquals("Video 2026-12-26 at 09.05.07.mp4", nameByDate("24.mp4", "video/mp4", taken))
        assertEquals("Photo 2026-12-26 at 09.05.07", nameByDate("24", null, taken))
    }
}
