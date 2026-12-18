package com.voltlite.app.update

import com.voltlite.app.platform.VoltPlatform
import com.voltlite.app.protocol.TuyaCrypto
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.io.File
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.zip.GZIPInputStream

@Serializable
data class ReleaseAsset(
    val name: String,
    val downloadUrl: String,
    val sizeBytes: Long,
    val apiUrl: String = "",
)

@Serializable
data class AppReleaseInfo(
    val tagName: String,
    val version: String,
    val title: String,
    val releaseNotes: String,
    val htmlUrl: String,
    val publishedAt: String,
    val asset: ReleaseAsset?,
    val checksumAsset: ReleaseAsset?,
)

sealed interface UpdateState {
    data object Idle : UpdateState
    data object Checking : UpdateState
    data object UpToDate : UpdateState
    data class Available(val release: AppReleaseInfo) : UpdateState
    data class Downloading(
        val release: AppReleaseInfo,
        val progress: Float,
        val downloadedBytes: Long,
        val totalBytes: Long,
    ) : UpdateState
    data class Verifying(val release: AppReleaseInfo) : UpdateState
    data class ReadyToInstall(
        val release: AppReleaseInfo,
        val file: File,
        val statusNote: String? = null,
    ) : UpdateState
    data class Installed(val message: String) : UpdateState
    data class Error(
        val message: String,
        val release: AppReleaseInfo? = null,
        val requiresAuth: Boolean = false,
    ) : UpdateState
}

class InstallPermissionRequiredException(message: String) : Exception(message)

class GitHubAuthRequiredException(message: String) : Exception(message)

class AppUpdateManager(
    private val platform: VoltPlatform,
    private val scope: CoroutineScope,
    private val clock: () -> Long = System::currentTimeMillis,
) {
    private val _state = MutableStateFlow<UpdateState>(UpdateState.Idle)
    val state: StateFlow<UpdateState> = _state.asStateFlow()

    val currentVersion: String
        get() = platform.appVersion

    private var activeJob: Job? = null

    fun checkForUpdate(force: Boolean = false) {
        activeJob?.cancel()
        activeJob = scope.launch {
            try {
                if (!force) {
                    val lastCheck = platform.store.getString(KEY_LAST_CHECK_MS)?.toLongOrNull() ?: 0L
                    val now = clock()
                    if (now - lastCheck < AUTO_CHECK_INTERVAL_MS) {
                        return@launch
                    }
                }

                _state.value = UpdateState.Checking
                val release = fetchLatestRelease()
                platform.store.putString(KEY_LAST_CHECK_MS, clock().toString())

                if (!force) {
                    val skipped = platform.store.getString(KEY_SKIPPED_VERSION)
                    if (skipped != null && compareVersions(skipped, release.version) == 0) {
                        _state.value = UpdateState.Idle
                        return@launch
                    }
                }

                if (compareVersions(platform.appVersion, release.version) >= 0) {
                    _state.value = UpdateState.UpToDate
                } else {
                    _state.value = UpdateState.Available(release)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: GitHubAuthRequiredException) {
                if (force) {
                    _state.value = UpdateState.Error(
                        message = e.message ?: "Authentification GitHub requise (dépôt privé).",
                        release = null,
                        requiresAuth = true,
                    )
                } else {
                    _state.value = UpdateState.Idle
                }
            } catch (e: Exception) {
                if (force) {
                    _state.value = UpdateState.Error(
                        message = e.message ?: "Impossible de vérifier les mises à jour.",
                        release = null
                    )
                } else {
                    _state.value = UpdateState.Idle
                }
            }
        }
    }

    fun downloadUpdate(release: AppReleaseInfo) {
        activeJob?.cancel()
        activeJob = scope.launch {
            val asset = release.asset
            if (asset == null) {
                _state.value = UpdateState.Error(
                    message = "Aucun fichier compatible trouvé pour cette plateforme.",
                    release = release
                )
                return@launch
            }

            val checksumAsset = release.checksumAsset
            if (checksumAsset == null) {
                _state.value = UpdateState.Error(
                    message = "Fichier SHA256SUMS.txt manquant pour cette version. Installation bloquée par sécurité.",
                    release = release
                )
                return@launch
            }

            val cacheDir = withContext(Dispatchers.IO) { platform.updateCacheDir.apply { mkdirs() } }
            val targetFile = try {
                sanitizeCacheFile(cacheDir, asset.name)
            } catch (e: Exception) {
                _state.value = UpdateState.Error(
                    message = e.message ?: "Nom de fichier de mise à jour invalide.",
                    release = release
                )
                return@launch
            }
            val authToken = withContext(Dispatchers.IO) { resolveAuthToken() }
            val assetUrl = selectDownloadUrl(asset, authToken)
            val checksumUrl = selectDownloadUrl(checksumAsset, authToken)
            val useApiOctetStream = authToken != null
            try {
                _state.value = UpdateState.Downloading(release, 0f, 0L, asset.sizeBytes)
                downloadToFile(
                    urlString = assetUrl,
                    dest = targetFile,
                    expectedSize = asset.sizeBytes,
                    maxBytes = MAX_ASSET_DOWNLOAD_BYTES,
                    authToken = authToken,
                    acceptHeader = if (useApiOctetStream && asset.apiUrl.isNotBlank()) OCTET_STREAM_MIME else null,
                ) { progress, downloaded, total ->
                    _state.value = UpdateState.Downloading(release, progress, downloaded, total)
                }

                _state.value = UpdateState.Verifying(release)
                val checksumFile = sanitizeCacheFile(cacheDir, checksumAsset.name)
                downloadToFile(
                    urlString = checksumUrl,
                    dest = checksumFile,
                    expectedSize = checksumAsset.sizeBytes,
                    maxBytes = MAX_CHECKSUM_DOWNLOAD_BYTES,
                    authToken = authToken,
                    acceptHeader = if (useApiOctetStream && checksumAsset.apiUrl.isNotBlank()) OCTET_STREAM_MIME else null,
                ) { _, _, _ -> }
                val checksumText = withContext(Dispatchers.IO) {
                    val text = checksumFile.readText()
                    checksumFile.delete()
                    text
                }
                val expected = parseSha256Sums(checksumText, asset.name)
                if (expected == null) {
                    withContext(Dispatchers.IO) { targetFile.delete() }
                    _state.value = UpdateState.Error(
                        message = "Somme de contrôle introuvable pour ${asset.name}.",
                        release = release
                    )
                    return@launch
                }
                val actual = withContext(Dispatchers.IO) { computeSha256(targetFile) }
                if (!actual.equals(expected, ignoreCase = true)) {
                    withContext(Dispatchers.IO) { targetFile.delete() }
                    _state.value = UpdateState.Error(
                        message = "Échec de la vérification SHA-256. Le fichier téléchargé est corrompu.",
                        release = release
                    )
                    return@launch
                }

                _state.value = UpdateState.ReadyToInstall(release, targetFile)
            } catch (e: CancellationException) {
                withContext(Dispatchers.IO) { targetFile.delete() }
                throw e
            } catch (e: Exception) {
                withContext(Dispatchers.IO) { targetFile.delete() }
                _state.value = UpdateState.Error(
                    message = e.message ?: "Échec du téléchargement de la mise à jour.",
                    release = release
                )
            }
        }
    }

    fun installReadyUpdate() {
        val current = _state.value as? UpdateState.ReadyToInstall ?: return
        activeJob?.cancel()
        activeJob = scope.launch {
            try {
                val result = platform.installDownloadedUpdate(current.file, current.release.tagName)
                result.onSuccess { message ->
                    _state.value = UpdateState.Installed(message)
                }.onFailure { err ->
                    if (err is InstallPermissionRequiredException) {
                        _state.value = current.copy(statusNote = err.message)
                    } else {
                        _state.value = UpdateState.Error(
                            message = err.message ?: "Échec de l'installation de la mise à jour.",
                            release = current.release
                        )
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                _state.value = UpdateState.Error(
                    message = e.message ?: "Échec de l'installation de la mise à jour.",
                    release = current.release
                )
            }
        }
    }

    fun skipVersion(version: String) {
        platform.store.putString(KEY_SKIPPED_VERSION, stripVersionPrefix(version))
        _state.value = UpdateState.Idle
    }

    fun saveGitHubTokenAndRecheck(rawToken: String) {
        val cleaned = rawToken.trim()
        if (cleaned.isEmpty()) {
            platform.store.remove(KEY_GITHUB_TOKEN)
        } else {
            platform.store.putString(KEY_GITHUB_TOKEN, cleaned)
        }
        checkForUpdate(force = true)
    }

    fun dismiss() {
        activeJob?.cancel()
        activeJob = null
        _state.value = UpdateState.Idle
    }

    fun openReleasePage(release: AppReleaseInfo): Boolean = platform.openUrl(release.htmlUrl)

    fun close() {
        activeJob?.cancel()
        activeJob = null
    }

    private fun resolveAuthToken(): String? {
        platform.store.getString(KEY_GITHUB_TOKEN)?.trim()?.takeIf { it.isNotEmpty() }?.let { return it }
        return platform.resolveGitHubToken()?.trim()?.takeIf { it.isNotEmpty() }
    }

    private suspend fun fetchLatestRelease(): AppReleaseInfo = withContext(Dispatchers.IO) {
        val token = resolveAuthToken()
        val connection = (URL(GITHUB_API_URL).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            setRequestProperty("Accept", "application/vnd.github+json")
            setRequestProperty("User-Agent", "VoltLite/${platform.appVersion}")
            if (token != null) {
                setRequestProperty("Authorization", "Bearer $token")
            }
            connectTimeout = HTTP_TIMEOUT_MS
            readTimeout = HTTP_TIMEOUT_MS
            instanceFollowRedirects = true
        }
        try {
            val code = connection.responseCode
            val stream = if (code >= 400) connection.errorStream else connection.inputStream
            val body = stream?.bufferedReader()?.use { it.readText() }.orEmpty()
            if (code == HttpURLConnection.HTTP_UNAUTHORIZED ||
                code == HttpURLConnection.HTTP_FORBIDDEN ||
                code == HttpURLConnection.HTTP_NOT_FOUND
            ) {
                val hint = if (token == null) {
                    "Le dépôt GitHub VoltLite est privé ou inaccessible sans authentification (HTTP $code). " +
                        "Renseignez un jeton GitHub (lecture seule) ci-dessous, ou passez le dépôt en public."
                } else {
                    "Accès GitHub refusé (HTTP $code). Vérifiez que votre jeton GitHub dispose de l'accès en lecture au dépôt."
                }
                throw GitHubAuthRequiredException(hint)
            }
            if (code != HttpURLConnection.HTTP_OK) {
                error("Erreur GitHub (HTTP $code) lors de la vérification des mises à jour.")
            }
            parseReleaseJson(body, platform.isDesktop)
        } finally {
            connection.disconnect()
        }
    }

    private suspend fun downloadToFile(
        urlString: String,
        dest: File,
        expectedSize: Long,
        maxBytes: Long,
        authToken: String? = null,
        acceptHeader: String? = null,
        onProgress: (Float, Long, Long) -> Unit,
    ) = withContext(Dispatchers.IO) {
        var currentUrl = urlString
        var redirects = 0
        var connection: HttpURLConnection? = null
        try {
            while (true) {
                if (!isAllowedDownloadUrl(currentUrl)) {
                    error("URL de téléchargement non autorisée (HTTPS GitHub requis).")
                }
                val isApiHost = isGitHubApiHost(currentUrl)
                val conn = (URL(currentUrl).openConnection() as HttpURLConnection).apply {
                    requestMethod = "GET"
                    setRequestProperty("User-Agent", "VoltLite/${platform.appVersion}")
                    // Only attach GitHub auth/Accept on api.github.com; never forward Bearer tokens to CDN redirects.
                    if (isApiHost && authToken != null) {
                        setRequestProperty("Authorization", "Bearer $authToken")
                    }
                    if (isApiHost && acceptHeader != null) {
                        setRequestProperty("Accept", acceptHeader)
                    }
                    connectTimeout = HTTP_TIMEOUT_MS
                    readTimeout = DOWNLOAD_READ_TIMEOUT_MS
                    instanceFollowRedirects = false
                }
                connection = conn
                val code = conn.responseCode
                if (code in 301..303 || code == 307 || code == 308) {
                    val location = conn.getHeaderField("Location")
                    conn.disconnect()
                    if (location.isNullOrBlank()) {
                        error("Redirection HTTP invalide lors du téléchargement.")
                    }
                    if (++redirects > MAX_REDIRECTS) {
                        error("Trop de redirections HTTP lors du téléchargement.")
                    }
                    currentUrl = URL(URL(currentUrl), location).toString()
                    continue
                }
                if (code != HttpURLConnection.HTTP_OK) {
                    error("Échec du téléchargement (HTTP $code).")
                }
                val contentLength = conn.contentLengthLong
                if (contentLength > maxBytes) {
                    error("Le fichier dépasse la taille maximale autorisée.")
                }
                val totalBytes = contentLength.takeIf { it > 0L } ?: expectedSize
                dest.parentFile?.mkdirs()
                conn.inputStream.use { input ->
                    dest.outputStream().use { output ->
                        val buffer = ByteArray(IO_BUFFER_SIZE)
                        var downloaded = 0L
                        var lastReportMs = 0L
                        var read: Int
                        while (input.read(buffer).also { read = it } != -1) {
                            downloaded += read
                            if (downloaded > maxBytes) {
                                error("Le téléchargement dépasse la taille maximale autorisée.")
                            }
                            output.write(buffer, 0, read)
                            val now = System.currentTimeMillis()
                            if (now - lastReportMs >= PROGRESS_THROTTLE_MS || (totalBytes > 0L && downloaded >= totalBytes)) {
                                lastReportMs = now
                                val progress = if (totalBytes > 0L) {
                                    (downloaded.toFloat() / totalBytes.toFloat()).coerceIn(0f, 1f)
                                } else {
                                    0f
                                }
                                onProgress(progress, downloaded, totalBytes)
                            }
                        }
                    }
                }
                break
            }
        } finally {
            connection?.disconnect()
        }
    }

    companion object {
        const val GITHUB_API_URL = "https://api.github.com/repos/RNK123/VoltLite/releases/latest"
        const val KEY_SKIPPED_VERSION = "skipped_update_version"
        const val KEY_LAST_CHECK_MS = "last_update_check_ms"
        const val KEY_GITHUB_TOKEN = "github_update_token"
        const val AUTO_CHECK_INTERVAL_MS = 6L * 60L * 60L * 1000L
        const val MAX_ASSET_DOWNLOAD_BYTES = 256L * 1024L * 1024L
        const val MAX_CHECKSUM_DOWNLOAD_BYTES = 1L * 1024L * 1024L
        const val MAX_EXTRACTED_ENTRY_BYTES = 256L * 1024L * 1024L
        private const val OCTET_STREAM_MIME = "application/octet-stream"
        private const val MAX_REDIRECTS = 5
        private const val HTTP_TIMEOUT_MS = 10_000
        private const val DOWNLOAD_READ_TIMEOUT_MS = 30_000
        private const val IO_BUFFER_SIZE = 32_768
        private const val PROGRESS_THROTTLE_MS = 100L
        private const val TAR_BLOCK_SIZE = 512

        private val json = Json { ignoreUnknownKeys = true }

        fun isGitHubApiHost(urlString: String): Boolean {
            val parsed = runCatching { URL(urlString) }.getOrNull() ?: return false
            return parsed.protocol.equals("https", ignoreCase = true) &&
                parsed.host.equals("api.github.com", ignoreCase = true)
        }

        fun selectDownloadUrl(asset: ReleaseAsset, authToken: String?): String =
            if (!authToken.isNullOrBlank() && asset.apiUrl.isNotBlank()) asset.apiUrl else asset.downloadUrl

        fun isAllowedDownloadUrl(urlString: String): Boolean {
            val parsed = runCatching { URL(urlString) }.getOrNull() ?: return false
            if (!parsed.protocol.equals("https", ignoreCase = true)) return false
            val host = parsed.host.lowercase()
            return host == "github.com" ||
                host == "api.github.com" ||
                host.endsWith(".githubusercontent.com")
        }

        fun sanitizeCacheFile(cacheDir: File, rawName: String): File {
            if (rawName.contains('/') || rawName.contains('\\') || rawName.contains("..")) {
                error("Nom de fichier non sécurisé : $rawName")
            }
            val safeName = File(rawName).name
            if (safeName.isBlank() || safeName == "." || safeName == "..") {
                error("Nom de fichier invalide.")
            }
            val canonicalDir = cacheDir.canonicalFile
            val candidate = File(canonicalDir, safeName).canonicalFile
            val prefix = canonicalDir.path.trimEnd(File.separatorChar) + File.separator
            if (!candidate.path.startsWith(prefix)) {
                error("Chemin de fichier hors du dossier de cache.")
            }
            return candidate
        }

        fun stripVersionPrefix(version: String): String =
            version.trim().removePrefix("v").removePrefix("V")

        fun compareVersions(a: String, b: String): Int {
            val cleanA = stripVersionPrefix(a)
            val cleanB = stripVersionPrefix(b)

            val mainA = cleanA.substringBefore('-').split('.').map { it.toIntOrNull() ?: 0 }
            val mainB = cleanB.substringBefore('-').split('.').map { it.toIntOrNull() ?: 0 }

            val maxMain = maxOf(mainA.size, mainB.size)
            for (i in 0 until maxMain) {
                val numA = mainA.getOrElse(i) { 0 }
                val numB = mainB.getOrElse(i) { 0 }
                if (numA != numB) return numA.compareTo(numB)
            }

            val preA = cleanA.substringAfter('-', "").takeIf { cleanA.contains('-') && it.isNotEmpty() }
            val preB = cleanB.substringAfter('-', "").takeIf { cleanB.contains('-') && it.isNotEmpty() }

            if (preA == null && preB == null) return 0
            if (preA == null) return 1
            if (preB == null) return -1

            val partsA = preA.split('.')
            val partsB = preB.split('.')
            val maxPre = maxOf(partsA.size, partsB.size)
            for (i in 0 until maxPre) {
                val pA = partsA.getOrNull(i) ?: return -1
                val pB = partsB.getOrNull(i) ?: return 1
                val intA = pA.toIntOrNull()
                val intB = pB.toIntOrNull()
                val cmp = when {
                    intA != null && intB != null -> intA.compareTo(intB)
                    intA != null -> -1
                    intB != null -> 1
                    else -> pA.compareTo(pB)
                }
                if (cmp != 0) return cmp
            }
            return 0
        }

        fun parseReleaseJson(jsonText: String, isDesktop: Boolean): AppReleaseInfo {
            val obj = json.decodeFromString<JsonElement>(jsonText).jsonObject
            val tagName = obj["tag_name"]?.jsonPrimitive?.content.orEmpty()
            val version = stripVersionPrefix(tagName)
            val title = obj["name"]?.jsonPrimitive?.content?.takeIf { it.isNotBlank() } ?: tagName
            val releaseNotes = obj["body"]?.jsonPrimitive?.content.orEmpty()
            val htmlUrl = obj["html_url"]?.jsonPrimitive?.content.orEmpty()
            val publishedAt = obj["published_at"]?.jsonPrimitive?.content.orEmpty()

            var matchedAsset: ReleaseAsset? = null
            var checksumAsset: ReleaseAsset? = null

            val assets = obj["assets"]?.jsonArray ?: JsonArray(emptyList())
            for (element in assets) {
                val assetObj = element.jsonObject
                val name = assetObj["name"]?.jsonPrimitive?.content.orEmpty()
                val downloadUrl = assetObj["browser_download_url"]?.jsonPrimitive?.content.orEmpty()
                val apiUrl = assetObj["url"]?.jsonPrimitive?.content.orEmpty()
                val size = assetObj["size"]?.jsonPrimitive?.content?.toLongOrNull() ?: 0L
                val lower = name.lowercase()

                when {
                    lower == "sha256sums.txt" -> checksumAsset = ReleaseAsset(name, downloadUrl, size, apiUrl)
                    isDesktop && lower.endsWith("-linux-x86_64.tar.gz") ->
                        matchedAsset = ReleaseAsset(name, downloadUrl, size, apiUrl)
                    !isDesktop && lower.endsWith("-android.apk") ->
                        matchedAsset = ReleaseAsset(name, downloadUrl, size, apiUrl)
                }
            }

            return AppReleaseInfo(
                tagName = tagName,
                version = version,
                title = title,
                releaseNotes = releaseNotes,
                htmlUrl = htmlUrl,
                publishedAt = publishedAt,
                asset = matchedAsset,
                checksumAsset = checksumAsset,
            )
        }

        fun parseSha256Sums(content: String, fileName: String): String? {
            val target = fileName.trim().lowercase()
            for (line in content.lineSequence()) {
                val trimmed = line.trim()
                if (trimmed.isEmpty() || trimmed.startsWith("#")) continue
                val firstSpace = trimmed.indexOfFirst { it.isWhitespace() }
                if (firstSpace <= 0) continue
                val hash = trimmed.substring(0, firstSpace).trim()
                val rest = trimmed.substring(firstSpace).trim().removePrefix("*")
                val baseName = rest.substringAfterLast('/')
                if (rest.lowercase() == target || baseName.lowercase() == target) {
                    return hash.lowercase()
                }
            }
            return null
        }

        fun computeSha256(file: File): String {
            val digest = MessageDigest.getInstance("SHA-256")
            file.inputStream().use { input ->
                val buffer = ByteArray(IO_BUFFER_SIZE)
                var read: Int
                while (input.read(buffer).also { read = it } != -1) {
                    digest.update(buffer, 0, read)
                }
            }
            val bytes = digest.digest()
            val out = CharArray(bytes.size * 2)
            for (i in bytes.indices) {
                val v = bytes[i].toInt() and 0xFF
                out[i * 2] = TuyaCrypto.HEX_CHARS[v ushr 4]
                out[i * 2 + 1] = TuyaCrypto.HEX_CHARS[v and 0x0F]
            }
            return String(out)
        }

        fun extractFromTarGz(
            tarGzFile: File,
            outputFile: File,
            entryPredicate: (String) -> Boolean,
        ): Boolean {
            tarGzFile.inputStream().use { raw ->
                GZIPInputStream(raw, IO_BUFFER_SIZE).use { gzip ->
                    val header = ByteArray(TAR_BLOCK_SIZE)
                    val buffer = ByteArray(IO_BUFFER_SIZE)
                    var nextEntryPathOverride: String? = null

                    while (true) {
                        if (!readFully(gzip, header, TAR_BLOCK_SIZE)) return false
                        if (header.all { it == 0.toByte() }) return false

                        val name = readNullTerminatedAscii(header, 0, 100)
                        val prefix = readNullTerminatedAscii(header, 345, 155)
                        val headerName = if (prefix.isNotEmpty()) "$prefix/$name" else name

                        val sizeOctal = readNullTerminatedAscii(header, 124, 12).trim()
                        val size = if (sizeOctal.isEmpty()) 0L else (sizeOctal.toLongOrNull(8) ?: return false)
                        if (size < 0L || size > MAX_EXTRACTED_ENTRY_BYTES) return false
                        val typeFlag = header[156].toInt().toChar()

                        val rem = size % TAR_BLOCK_SIZE
                        val pad = if (rem == 0L) 0L else TAR_BLOCK_SIZE - rem

                        // Handle PAX extended header ('x') and GNU LongName ('L') for paths > 100 chars.
                        if ((typeFlag == 'x' || typeFlag == 'L') && size in 1L..65_536L) {
                            val metaBytes = ByteArray(size.toInt())
                            if (!readFully(gzip, metaBytes, metaBytes.size)) return false
                            if (pad > 0L && !skipFully(gzip, pad, buffer)) return false
                            nextEntryPathOverride = if (typeFlag == 'L') {
                                readNullTerminatedAscii(metaBytes, 0, metaBytes.size)
                            } else {
                                parsePaxPath(metaBytes)
                            }
                            continue
                        }

                        val fullName = nextEntryPathOverride ?: headerName
                        nextEntryPathOverride = null
                        if (fullName.split('/', '\\').any { it == ".." }) return false

                        val isRegularFile = typeFlag == '0' || typeFlag == '\u0000'
                        if (isRegularFile && entryPredicate(fullName)) {
                            outputFile.parentFile?.mkdirs()
                            outputFile.outputStream().use { out ->
                                var remaining = size
                                while (remaining > 0L) {
                                    val toRead = minOf(buffer.size.toLong(), remaining).toInt()
                                    val n = gzip.read(buffer, 0, toRead)
                                    if (n <= 0) return false
                                    out.write(buffer, 0, n)
                                    remaining -= n
                                }
                            }
                            return true
                        } else {
                            if (!skipFully(gzip, size + pad, buffer)) return false
                        }
                    }
                }
            }
        }

        private fun parsePaxPath(metaBytes: ByteArray): String? {
            val text = String(metaBytes, Charsets.UTF_8)
            var idx = 0
            while (idx < text.length) {
                val spaceIdx = text.indexOf(' ', idx)
                if (spaceIdx <= idx) break
                val recordLen = text.substring(idx, spaceIdx).toIntOrNull() ?: break
                if (recordLen <= 0 || idx + recordLen > text.length) break
                val record = text.substring(spaceIdx + 1, idx + recordLen).trimEnd('\n')
                if (record.startsWith("path=")) {
                    return record.removePrefix("path=")
                }
                idx += recordLen
            }
            return null
        }

        private fun readNullTerminatedAscii(bytes: ByteArray, offset: Int, length: Int): String {
            var end = offset
            val limit = minOf(offset + length, bytes.size)
            while (end < limit && bytes[end] != 0.toByte()) {
                end++
            }
            return String(bytes, offset, end - offset, Charsets.UTF_8).trim()
        }

        private fun readFully(input: InputStream, dest: ByteArray, length: Int): Boolean {
            var offset = 0
            while (offset < length) {
                val n = input.read(dest, offset, length - offset)
                if (n <= 0) return false
                offset += n
            }
            return true
        }

        private fun skipFully(input: InputStream, bytesToSkip: Long, buffer: ByteArray): Boolean {
            var remaining = bytesToSkip
            while (remaining > 0L) {
                val toRead = minOf(buffer.size.toLong(), remaining).toInt()
                val n = input.read(buffer, 0, toRead)
                if (n <= 0) return false
                remaining -= n
            }
            return true
        }
    }
}
