package com.voltlite.app.protocol

import androidx.compose.runtime.Immutable
import com.voltlite.app.model.DeviceConfig
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.io.ByteArrayOutputStream
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.HttpURLConnection
import java.net.Inet4Address
import java.net.InetAddress
import java.net.NetworkInterface
import java.net.SocketTimeoutException
import java.net.URI

@Immutable
data class PhoneSyncPeer(
    val ip: String,
    val port: Int,
    val deviceCount: Int,
    val names: List<String> = emptyList()
)

sealed interface PhoneSyncClientState {
    data object Idle : PhoneSyncClientState
    data object Searching : PhoneSyncClientState
    data class Found(val peers: List<PhoneSyncPeer>) : PhoneSyncClientState
    data object NotFound : PhoneSyncClientState
    data class Syncing(val peer: PhoneSyncPeer) : PhoneSyncClientState
    data class Synced(val importedCount: Int, val peer: PhoneSyncPeer? = null) : PhoneSyncClientState
    data class Error(val message: String) : PhoneSyncClientState
}

/**
 * Client counterpart to [PhoneSyncServer] used on Desktop (and optionally Android) to
 * auto-discover a phone running VoltLite over LAN UDP broadcast (port 47832), probe a
 * manual IP:port via HTTP `/info`, fetch `/export`, and parse exported [DeviceConfig]s.
 */
object PhoneSyncClient {

    private const val DISCOVER_MAGIC = "VOLTLITE_DISCOVER"
    private const val DEFAULT_DISCOVER_TIMEOUT_MS = 2_500L
    private const val EARLY_EXIT_AFTER_FOUND_MS = 450L
    private const val SOCKET_POLL_MS = 180
    private const val UDP_REPLY_BUF_SIZE = 4096
    private const val HTTP_CONNECT_TIMEOUT_MS = 2_500
    private const val HTTP_INFO_READ_TIMEOUT_MS = 2_500
    private const val HTTP_EXPORT_READ_TIMEOUT_MS = 5_000
    private const val MAX_EXPORT_BYTES = 4 * 1024 * 1024

    private val json = Json { ignoreUnknownKeys = true }
    private val deviceListSerializer = ListSerializer(DeviceConfig.serializer())

    suspend fun discoverPhones(
        timeoutMs: Long = DEFAULT_DISCOVER_TIMEOUT_MS,
        udpPort: Int = PhoneSyncServer.DEFAULT_PORT,
        broadcastTargets: List<InetAddress>? = null
    ): List<PhoneSyncPeer> = withContext(Dispatchers.IO) {
        val targets = broadcastTargets ?: resolveBroadcastTargets()
        if (targets.isEmpty()) return@withContext emptyList()

        val found = LinkedHashMap<String, PhoneSyncPeer>()
        val probeBytes = DISCOVER_MAGIC.toByteArray(Charsets.UTF_8)
        val recvBuf = ByteArray(UDP_REPLY_BUF_SIZE)
        val recvPacket = DatagramPacket(recvBuf, recvBuf.size)

        runCatching {
            DatagramSocket().use { socket ->
                socket.broadcast = true
                socket.soTimeout = SOCKET_POLL_MS

                val startMs = System.currentTimeMillis()
                val deadlineMs = startMs + timeoutMs.coerceAtLeast(300L)
                var firstFoundAtMs = 0L
                var nextPulseIndex = 0
                val pulseOffsetsMs = longArrayOf(0L, 450L, 1_000L)

                while (true) {
                    val now = System.currentTimeMillis()
                    if (now >= deadlineMs) break
                    if (firstFoundAtMs > 0L && now - firstFoundAtMs >= EARLY_EXIT_AFTER_FOUND_MS) break

                    while (nextPulseIndex < pulseOffsetsMs.size && now - startMs >= pulseOffsetsMs[nextPulseIndex]) {
                        for (addr in targets) {
                            runCatching {
                                socket.send(DatagramPacket(probeBytes, probeBytes.size, addr, udpPort))
                            }
                        }
                        nextPulseIndex++
                    }

                    try {
                        recvPacket.length = recvBuf.size
                        socket.receive(recvPacket)
                        val payload = String(recvPacket.data, recvPacket.offset, recvPacket.length, Charsets.UTF_8)
                        val senderIp = recvPacket.address?.hostAddress.orEmpty()
                        val peer = parseInfoJson(payload, fallbackIp = senderIp, fallbackPort = udpPort)
                        if (peer != null) {
                            val key = "${peer.ip}:${peer.port}"
                            found[key] = peer
                            if (firstFoundAtMs == 0L) {
                                firstFoundAtMs = System.currentTimeMillis()
                            }
                        }
                    } catch (_: SocketTimeoutException) {
                        // Continue polling until deadline or early exit.
                    }
                }
            }
        }
        found.values.toList()
    }

    suspend fun probePhone(
        addressInput: String,
        defaultPort: Int = PhoneSyncServer.DEFAULT_PORT
    ): Result<PhoneSyncPeer> = withContext(Dispatchers.IO) {
        val (host, port) = parseHostPort(addressInput, defaultPort)
            ?: return@withContext Result.failure(
                IllegalArgumentException("Adresse invalide (exemple : 192.168.1.42 ou 192.168.1.42:47832).")
            )
        httpGetText("http://$host:$port/info", HTTP_INFO_READ_TIMEOUT_MS).mapCatching { body ->
            parseInfoJson(body, fallbackIp = host, fallbackPort = port)
                ?: error("L'hôte $host:$port n'est pas un serveur VoltLite valide.")
        }
    }

    suspend fun fetchExportJson(ip: String, port: Int): Result<String> = withContext(Dispatchers.IO) {
        httpGetText("http://$ip:$port/export", HTTP_EXPORT_READ_TIMEOUT_MS)
    }

    fun parseExportedDevices(rawJson: String): Result<List<DeviceConfig>> = runCatching {
        val trimmed = rawJson.trim()
        if (trimmed.isEmpty()) error("JSON vide.")
        val root = json.parseToJsonElement(trimmed)
        val devicesElement = when (root) {
            is JsonArray -> root
            is JsonObject -> root["devices"] as? JsonArray
                ?: error("Champ « devices » manquant dans le JSON.")
            else -> error("Format JSON non reconnu.")
        }
        val decoded = json.decodeFromJsonElement(deviceListSerializer, devicesElement)
            .filter { it.id.isNotBlank() || it.deviceId.isNotBlank() }
        if (decoded.isEmpty()) {
            error("Aucun appareil trouvé dans les données synchronisées.")
        }
        decoded
    }

    internal fun parseHostPort(
        rawInput: String,
        defaultPort: Int = PhoneSyncServer.DEFAULT_PORT
    ): Pair<String, Int>? {
        val cleaned = rawInput.trim()
            .removePrefix("http://")
            .removePrefix("https://")
            .substringBefore('/')
            .trim()
        if (cleaned.isEmpty()) return null

        val colonIdx = cleaned.lastIndexOf(':')
        val host: String
        val port: Int
        if (colonIdx > 0 && cleaned.indexOf(':') == colonIdx) {
            host = cleaned.substring(0, colonIdx).trim()
            port = cleaned.substring(colonIdx + 1).trim().toIntOrNull() ?: return null
        } else {
            host = cleaned
            port = defaultPort
        }
        if (host.isEmpty() || port !in 1..65535) return null
        if (host.any { it.isWhitespace() }) return null
        return host to port
    }

    internal fun parseInfoJson(
        payload: String,
        fallbackIp: String,
        fallbackPort: Int
    ): PhoneSyncPeer? = runCatching {
        val obj = json.parseToJsonElement(payload).jsonObject
        val app = obj["app"]?.jsonPrimitive?.contentOrNull
        if (app != "VoltLite") return null
        val ip = obj["ip"]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotBlank() } ?: fallbackIp
        if (ip.isBlank()) return null
        val port = obj["port"]?.jsonPrimitive?.intOrNull?.takeIf { it in 1..65535 } ?: fallbackPort
        val count = obj["deviceCount"]?.jsonPrimitive?.intOrNull?.coerceAtLeast(0) ?: 0
        val names = obj["names"]?.jsonArray
            ?.mapNotNull { it.jsonPrimitive.contentOrNull?.takeIf(String::isNotBlank) }
            .orEmpty()
        PhoneSyncPeer(
            ip = ip,
            port = port,
            deviceCount = count,
            names = names
        )
    }.getOrNull()

    private fun resolveBroadcastTargets(): List<InetAddress> {
        val targets = LinkedHashSet<InetAddress>()
        runCatching {
            val ifaces = NetworkInterface.getNetworkInterfaces() ?: return@runCatching
            while (ifaces.hasMoreElements()) {
                val iface = ifaces.nextElement()
                if (!iface.isUp || iface.isLoopback || iface.isPointToPoint) continue
                for (ia in iface.interfaceAddresses) {
                    val addr = ia.address
                    val bcast = ia.broadcast
                    if (addr is Inet4Address && bcast is Inet4Address && !bcast.isLoopbackAddress) {
                        targets += bcast
                    }
                }
            }
        }
        runCatching { targets += InetAddress.getByName("255.255.255.255") }
        return targets.toList()
    }

    private fun httpGetText(urlStr: String, readTimeoutMs: Int): Result<String> = runCatching {
        val conn = (URI(urlStr).toURL().openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            instanceFollowRedirects = false
            connectTimeout = HTTP_CONNECT_TIMEOUT_MS
            readTimeout = readTimeoutMs
            setRequestProperty("Accept", "application/json")
            setRequestProperty("Connection", "close")
        }
        try {
            val code = conn.responseCode
            if (code !in 200..299) {
                error("Réponse HTTP $code depuis le téléphone.")
            }
            conn.inputStream.use { input ->
                val out = ByteArrayOutputStream()
                val buf = ByteArray(8192)
                var total = 0
                while (true) {
                    val read = input.read(buf)
                    if (read <= 0) break
                    total += read
                    if (total > MAX_EXPORT_BYTES) error("Réponse trop volumineuse.")
                    out.write(buf, 0, read)
                }
                out.toString(Charsets.UTF_8.name())
            }
        } finally {
            conn.disconnect()
        }
    }
}
