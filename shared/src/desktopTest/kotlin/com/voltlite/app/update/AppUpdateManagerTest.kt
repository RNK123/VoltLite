package com.voltlite.app.update

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.file.Files
import java.util.zip.GZIPOutputStream

class AppUpdateManagerTest {

    @Test
    fun compareVersions_handlesPrefixesAndSemVerOrder() {
        assertEquals(0, AppUpdateManager.compareVersions("1.3.0", "v1.3.0"))
        assertEquals(0, AppUpdateManager.compareVersions("V2.0.1", "2.0.1"))
        assertTrue(AppUpdateManager.compareVersions("1.2.9", "1.3.0") < 0)
        assertTrue(AppUpdateManager.compareVersions("1.10.0", "1.2.0") > 0)
        assertTrue(AppUpdateManager.compareVersions("2.0.0", "1.9.9") > 0)
        assertEquals(0, AppUpdateManager.compareVersions("1.2", "1.2.0"))
    }

    @Test
    fun compareVersions_handlesPreReleaseSuffixes() {
        assertTrue(AppUpdateManager.compareVersions("1.3.0-beta.1", "1.3.0") < 0)
        assertTrue(AppUpdateManager.compareVersions("1.3.0", "1.3.0-rc.1") > 0)
        assertTrue(AppUpdateManager.compareVersions("1.3.0-alpha.2", "1.3.0-alpha.10") < 0)
        assertTrue(AppUpdateManager.compareVersions("1.3.0-alpha", "1.3.0-beta") < 0)
        assertEquals(0, AppUpdateManager.compareVersions("v1.3.0-rc.2", "1.3.0-rc.2"))
    }

    @Test
    fun parseReleaseJson_selectsAndroidAndDesktopAssets() {
        val sampleJson = """
            {
              "tag_name": "v1.4.0",
              "name": "VoltLite v1.4.0",
              "body": "## Nouveautés\n- Mise à jour intégrée",
              "html_url": "https://github.com/RNK123/VoltLite/releases/tag/v1.4.0",
              "published_at": "2026-12-18T10:00:00Z",
              "assets": [
                {
                  "name": "VoltLite-1.4.0-android.apk",
                  "url": "https://api.github.com/repos/RNK123/VoltLite/releases/assets/101",
                  "browser_download_url": "https://example.com/VoltLite-1.4.0-android.apk",
                  "size": 12345678
                },
                {
                  "name": "VoltLite-1.4.0-linux-x86_64.tar.gz",
                  "url": "https://api.github.com/repos/RNK123/VoltLite/releases/assets/102",
                  "browser_download_url": "https://example.com/VoltLite-1.4.0-linux-x86_64.tar.gz",
                  "size": 34567890
                },
                {
                  "name": "SHA256SUMS.txt",
                  "url": "https://api.github.com/repos/RNK123/VoltLite/releases/assets/103",
                  "browser_download_url": "https://example.com/SHA256SUMS.txt",
                  "size": 256
                }
              ]
            }
        """.trimIndent()

        val androidRelease = AppUpdateManager.parseReleaseJson(sampleJson, isDesktop = false)
        assertEquals("v1.4.0", androidRelease.tagName)
        assertEquals("1.4.0", androidRelease.version)
        assertEquals("VoltLite v1.4.0", androidRelease.title)
        assertEquals("https://github.com/RNK123/VoltLite/releases/tag/v1.4.0", androidRelease.htmlUrl)
        assertNotNull(androidRelease.asset)
        assertEquals("VoltLite-1.4.0-android.apk", androidRelease.asset?.name)
        assertEquals("https://api.github.com/repos/RNK123/VoltLite/releases/assets/101", androidRelease.asset?.apiUrl)
        assertEquals(12345678L, androidRelease.asset?.sizeBytes)
        assertEquals("SHA256SUMS.txt", androidRelease.checksumAsset?.name)

        val desktopRelease = AppUpdateManager.parseReleaseJson(sampleJson, isDesktop = true)
        assertNotNull(desktopRelease.asset)
        assertEquals("VoltLite-1.4.0-linux-x86_64.tar.gz", desktopRelease.asset?.name)
        assertEquals("https://api.github.com/repos/RNK123/VoltLite/releases/assets/102", desktopRelease.asset?.apiUrl)
        assertEquals(34567890L, desktopRelease.asset?.sizeBytes)
        assertEquals("SHA256SUMS.txt", desktopRelease.checksumAsset?.name)
    }

    @Test
    fun parseReleaseJson_handlesMissingPlatformAsset() {
        val sampleJson = """
            {
              "tag_name": "v1.4.0",
              "name": "",
              "body": "",
              "html_url": "https://github.com/RNK123/VoltLite/releases/tag/v1.4.0",
              "published_at": "2026-12-18T10:00:00Z",
              "assets": [
                {
                  "name": "PKGBUILD",
                  "browser_download_url": "https://example.com/PKGBUILD",
                  "size": 1024
                }
              ]
            }
        """.trimIndent()

        val release = AppUpdateManager.parseReleaseJson(sampleJson, isDesktop = false)
        assertEquals("v1.4.0", release.title)
        assertNull(release.asset)
        assertNull(release.checksumAsset)
    }

    @Test
    fun sha256_parseAndComputeMatch() {
        val tempDir = Files.createTempDirectory("voltlite-sha-test").toFile()
        try {
            val file = File(tempDir, "VoltLite-1.4.0-android.apk")
            file.writeText("hello voltlite")
            val digest = AppUpdateManager.computeSha256(file)
            assertEquals(64, digest.length)

            val sums = """
                ${digest.uppercase()}  VoltLite-1.4.0-android.apk
                0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef *VoltLite-1.4.0-linux-x86_64.tar.gz
            """.trimIndent()

            assertEquals(digest, AppUpdateManager.parseSha256Sums(sums, "VoltLite-1.4.0-android.apk"))
            assertEquals(
                "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
                AppUpdateManager.parseSha256Sums(sums, "VoltLite-1.4.0-linux-x86_64.tar.gz")
            )
            assertNull(AppUpdateManager.parseSha256Sums(sums, "missing.apk"))
        } finally {
            tempDir.deleteRecursively()
        }
    }

    @Test
    fun extractFromTarGz_extractsMatchingEntry() {
        val tempDir = Files.createTempDirectory("voltlite-tar-test").toFile()
        try {
            val payload = ByteArray(1500) { idx -> (idx % 251).toByte() }
            val tarGz = File(tempDir, "VoltLite-1.4.0-linux-x86_64.tar.gz")
            writeTarGz(
                tarGz,
                listOf(
                    "VoltLite-1.4.0-linux-x86_64/README.md" to "VoltLite README".toByteArray(),
                    "VoltLite-1.4.0-linux-x86_64/usr/lib/voltlite/voltlite.jar" to payload,
                )
            )

            val extractedJar = File(tempDir, "out.jar")
            val ok = AppUpdateManager.extractFromTarGz(tarGz, extractedJar) { name ->
                name.endsWith("/voltlite.jar")
            }
            assertTrue(ok)
            assertArrayEquals(payload, extractedJar.readBytes())

            val missingOut = File(tempDir, "missing.jar")
            val notFound = AppUpdateManager.extractFromTarGz(tarGz, missingOut) { name ->
                name.endsWith("/nonexistent.bin")
            }
            assertFalse(notFound)
        } finally {
            tempDir.deleteRecursively()
        }
    }

    @Test
    fun isAllowedDownloadUrl_enforcesHttpsAndGitHubHosts() {
        assertTrue(AppUpdateManager.isAllowedDownloadUrl("https://github.com/RNK123/VoltLite/releases/download/v1.4.0/VoltLite-1.4.0-android.apk"))
        assertTrue(AppUpdateManager.isAllowedDownloadUrl("https://objects.githubusercontent.com/github-production-release-asset/foo"))
        assertTrue(AppUpdateManager.isAllowedDownloadUrl("https://release-assets.githubusercontent.com/foo"))
        assertFalse(AppUpdateManager.isAllowedDownloadUrl("http://github.com/RNK123/VoltLite/releases/download/v1.4.0/a.apk"))
        assertFalse(AppUpdateManager.isAllowedDownloadUrl("https://evil.com/VoltLite.apk"))
        assertFalse(AppUpdateManager.isAllowedDownloadUrl("https://evilgithubusercontent.com/VoltLite.apk"))
    }

    @Test
    fun selectDownloadUrl_usesApiEndpointOnlyWhenAuthenticated_andNeverLeaksAuthOffApiHost() {
        val asset = ReleaseAsset(
            name = "VoltLite-1.4.0-android.apk",
            downloadUrl = "https://github.com/RNK123/VoltLite/releases/download/v1.4.0/VoltLite-1.4.0-android.apk",
            sizeBytes = 1024L,
            apiUrl = "https://api.github.com/repos/RNK123/VoltLite/releases/assets/101",
        )
        assertEquals(asset.downloadUrl, AppUpdateManager.selectDownloadUrl(asset, null))
        assertEquals(asset.downloadUrl, AppUpdateManager.selectDownloadUrl(asset, "   "))
        assertEquals(asset.apiUrl, AppUpdateManager.selectDownloadUrl(asset, "ghp_secret"))

        assertTrue(AppUpdateManager.isGitHubApiHost("https://api.github.com/repos/RNK123/VoltLite/releases/assets/101"))
        assertFalse(AppUpdateManager.isGitHubApiHost("https://objects.githubusercontent.com/signed-url"))
        assertFalse(AppUpdateManager.isGitHubApiHost("https://github.com/RNK123/VoltLite"))
        assertFalse(AppUpdateManager.isGitHubApiHost("http://api.github.com/repos/RNK123/VoltLite"))
    }

    @Test
    fun extractFromTarGz_supportsPaxLongPathHeader() {
        val tempDir = Files.createTempDirectory("voltlite-tar-pax-test").toFile()
        try {
            val longPath = "VoltLite-1.4.0-very-long-release-folder-name-exceeding-one-hundred-bytes-total-length-for-pax-test/usr/lib/voltlite/voltlite.jar"
            assertTrue(longPath.length > 100)
            val payload = "pax-jar-bytes".toByteArray()
            val tarGz = File(tempDir, "pax.tar.gz")

            val paxRecordBody = "path=$longPath\n"
            var recLen = paxRecordBody.toByteArray(Charsets.UTF_8).size + 2
            while ("$recLen $paxRecordBody".toByteArray(Charsets.UTF_8).size != recLen) {
                recLen = "$recLen $paxRecordBody".toByteArray(Charsets.UTF_8).size
            }
            val paxBytes = "$recLen $paxRecordBody".toByteArray(Charsets.UTF_8)

            writeRawTarGz(
                tarGz,
                listOf(
                    Triple("PaxHeaders/voltlite.jar", 'x', paxBytes),
                    Triple("truncated_name", '0', payload),
                )
            )
            val out = File(tempDir, "out.jar")
            val ok = AppUpdateManager.extractFromTarGz(tarGz, out) { it.endsWith("/voltlite.jar") }
            assertTrue(ok)
            assertArrayEquals(payload, out.readBytes())
        } finally {
            tempDir.deleteRecursively()
        }
    }

    @Test
    fun sanitizeCacheFile_blocksPathTraversal() {
        val tempDir = Files.createTempDirectory("voltlite-cache-test").toFile()
        try {
            val valid = AppUpdateManager.sanitizeCacheFile(tempDir, "VoltLite-1.4.0-android.apk")
            assertEquals(File(tempDir.canonicalFile, "VoltLite-1.4.0-android.apk"), valid)

            val rejected = runCatching {
                AppUpdateManager.sanitizeCacheFile(tempDir, "../evil.apk")
            }.isFailure
            assertTrue(rejected)
        } finally {
            tempDir.deleteRecursively()
        }
    }

    @Test
    fun extractFromTarGz_rejectsPathTraversalEntry() {
        val tempDir = Files.createTempDirectory("voltlite-tar-sec-test").toFile()
        try {
            val tarGz = File(tempDir, "evil.tar.gz")
            writeTarGz(
                tarGz,
                listOf("../escape/voltlite.jar" to "evil".toByteArray())
            )
            val out = File(tempDir, "out.jar")
            val ok = AppUpdateManager.extractFromTarGz(tarGz, out) { it.endsWith("voltlite.jar") }
            assertFalse(ok)
        } finally {
            tempDir.deleteRecursively()
        }
    }

    private fun writeTarGz(dest: File, entries: List<Pair<String, ByteArray>>) {
        writeRawTarGz(dest, entries.map { (name, content) -> Triple(name, '0', content) })
    }

    private fun writeRawTarGz(dest: File, entries: List<Triple<String, Char, ByteArray>>) {
        val tarBytes = ByteArrayOutputStream()
        for ((name, typeFlag, content) in entries) {
            val header = ByteArray(512)
            val nameBytes = name.toByteArray(Charsets.UTF_8)
            System.arraycopy(nameBytes, 0, header, 0, minOf(nameBytes.size, 100))
            "0000644\u0000".toByteArray(Charsets.US_ASCII).copyInto(header, 100)
            "0000000\u0000".toByteArray(Charsets.US_ASCII).copyInto(header, 108)
            "0000000\u0000".toByteArray(Charsets.US_ASCII).copyInto(header, 116)
            val octalSize = String.format("%011o\u0000", content.size)
            octalSize.toByteArray(Charsets.US_ASCII).copyInto(header, 124)
            "00000000000\u0000".toByteArray(Charsets.US_ASCII).copyInto(header, 136)
            header[156] = typeFlag.code.toByte()
            "ustar\u0000".toByteArray(Charsets.US_ASCII).copyInto(header, 257)
            "00".toByteArray(Charsets.US_ASCII).copyInto(header, 263)

            // Fill checksum field with spaces before computing checksum
            for (i in 148 until 156) header[i] = ' '.code.toByte()
            val checksum = header.sumOf { it.toInt() and 0xFF }
            String.format("%06o\u0000 ", checksum).toByteArray(Charsets.US_ASCII).copyInto(header, 148)

            tarBytes.write(header)
            tarBytes.write(content)
            val pad = (512 - (content.size % 512)) % 512
            if (pad > 0) tarBytes.write(ByteArray(pad))
        }
        // Two 512-byte zero blocks to mark end of archive
        tarBytes.write(ByteArray(1024))

        dest.outputStream().use { fos ->
            GZIPOutputStream(fos).use { gzip ->
                gzip.write(tarBytes.toByteArray())
            }
        }
    }
}
