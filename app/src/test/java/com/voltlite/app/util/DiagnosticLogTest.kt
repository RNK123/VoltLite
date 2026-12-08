package com.voltlite.app.util

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class DiagnosticLogTest {
    @get:Rule
    val tempFolder = TemporaryFolder()

    @Test
    fun `records sanitized entries and rotates cleanly past byte cap`() {
        val logFile = File(tempFolder.root, "diagnostics.log")
        DiagnosticLog.installToFile(logFile, maxSizeBytes = 512L)

        DiagnosticLog.record("ERROR", "tuya", "frame1\nframe2")
        DiagnosticLog.recordThrowable("ERROR", "lan", IllegalArgumentException("bad_packet"))

        val lines = DiagnosticLog.readRecent(10, logFile)
        assertEquals(2, lines.size)
        assertTrue(lines[0].contains("ERROR [tuya] frame1 frame2"))
        assertTrue(lines[1].contains("IllegalArgumentException: bad_packet"))

        DiagnosticLog.record("ERROR", "pad", "A".repeat(600))
        DiagnosticLog.record("ERROR", "fresh", "post_rotate")
        assertTrue(File(tempFolder.root, "diagnostics.log.1").exists())

        val post = DiagnosticLog.readRecent(10, logFile)
        assertEquals(1, post.size)
        assertTrue(post[0].contains("post_rotate"))
    }
}
