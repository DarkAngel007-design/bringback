package bringback.app

import com.google.zxing.BarcodeFormat
import com.google.zxing.qrcode.QRCodeWriter
import kotlin.random.Random
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class CodeScannerTest {
    /** As long as the real one: addresses, port, key and secret. */
    private val text =
        """{"hosts":["192.168.1.20","fe80::1c2d:3e4f:5a6b:7c8d"],"key":"${"0f".repeat(32)}","port":50123,""" +
            """"secret":"${"a1".repeat(16)}","v":1}"""

    /** A dim, noisy camera picture of the code. The camera adds bytes at the end of each row. */
    private fun picture(rowStride: Int, width: Int = 1280, height: Int = 720, size: Int = 420): ByteArray {
        val code = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, size, size)
        val random = Random(1)
        return ByteArray(rowStride * height) { spot ->
            val x = spot % rowStride - (width - size) / 2
            val y = spot / rowStride - (height - size) / 2
            val isDark = x in 0 until size && y in 0 until size && code[x, y]
            ((if (isDark) 45 else 140) + random.nextInt(-20, 20)).toByte()
        }
    }

    @Test
    fun `code in a camera picture is read`() {
        assertEquals(text, decodeCode(picture(rowStride = 1280), 1280, 1280, 720))
    }

    @Test
    fun `extra bytes at the end of rows do not matter`() {
        val whole = picture(rowStride = 1344)
        // Many phones leave out the extra bytes of the last row.
        assertEquals(text, decodeCode(whole.copyOf(whole.size - 64), 1344, 1280, 720))
    }

    @Test
    fun `picture without a code gives nothing`() {
        assertNull(decodeCode(ByteArray(1280 * 720) { 90 }, 1280, 1280, 720))
    }
}
