package bringback.app

import java.time.ZoneId
import kotlin.test.Test
import kotlin.test.assertEquals

class EvidenceTest {
    private val at = 1_798_390_000_000

    @Test
    fun `says the moment to the second, and in which time zone`() {
        assertEquals(
            "Sunday, 27 December 2026, 22:16:40 (UTC+05:30)",
            Evidence.moment(at, ZoneId.of("Asia/Kolkata"))
        )
        assertEquals("Sunday, 27 December 2026, 16:46:40 (UTC+00:00)", Evidence.moment(at, ZoneId.of("UTC")))
    }

    @Test
    fun `the name of the file has nothing that a computer refuses`() {
        assertEquals("Mac 2026-12-27 16.46.40", Evidence.fileName(at, ZoneId.of("UTC")))
    }
}
