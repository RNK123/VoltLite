package com.voltlite.app.protocol

import androidx.compose.runtime.Immutable
import com.voltlite.app.model.DeviceConfig
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.job
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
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
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.Socket
import java.net.SocketTimeoutException
import java.net.URI
import java.util.concurrent.ConcurrentHashMap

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
    private const val EARLY_EXIT_AFTER_FOUND_MS = 350L
    private const val SOCKET_POLL_MS = 180
    private const val UDP_REPLY_BUF_SIZE = 4096
    private const val TCP_ARP_CONNECT_TIMEOUT_MS = 350
    private const val TCP_SWEEP_CONNECT_TIMEOUT_MS = 220
    private const val TCP_SWEEP_HEADSTART_MS = 90L
    private const val TCP_SWEEP_CONCURRENCY = 64
    private const val HTTP_CONNECT_TIMEOUT_MS = 2_500
    private const val HTTP_INFO_READ_TIMEOUT_MS = 2_000
    private const val HTTP_EXPORT_READ_TIMEOUT_MS = 5_000
    private const val MAX_EXPORT_BYTES = 4 * 1024 * 1024

    private val json = Json { ignoreUnknownKeys = true }
    private val deviceListSerializer = ListSerializer(DeviceConfig.serializer())

    /**
     * Discovers phones running [PhoneSyncServer] via three complementary strategies in parallel:
     * 1. Instant ARP-table TCP probe on [udpPort] (~15-30 ms, bypasses Linux UFW UDP broadcast drops
     *    and Android Wi-Fi broadcast filtering).
     * 2. Fast parallel `/24` LAN TCP sweep on [udpPort] (~300 ms, works even with cold ARP cache).
     * 3. UDP broadcast (`VOLTLITE_DISCOVER`) on [udpPort].
     */
    suspend fun discoverPhones(
        timeoutMs: Long = DEFAULT_DISCOVER_TIMEOUT_MS,
        udpPort: Int = PhoneSyncServer.DEFAULT_PORT,
        broadcastTargets: List<InetAddress>? = null,
        enableTcpLanScan: Boolean = (broadcastTargets == null)
    ): List<PhoneSyncPeer> = withContext(Dispatchers.IO) {
        val found = ConcurrentHashMap<String, PhoneSyncPeer>()
        val firstFound = CompletableDeferred<Unit>()

        fun recordPeer(peer: PhoneSyncPeer) {
            found["${peer.ip}:${peer.port}"] = peer
            firstFound.complete(Unit)
        }

        val effectiveTimeout = timeoutMs.coerceAtLeast(300L)
        withTimeoutOrNull(effectiveTimeout) {
            coroutineScope {
                val udpJob = launch {
                    discoverViaUdp(
                        timeoutMs = effectiveTimeout,
                        udpPort = udpPort,
                        broadcastTargets = broadcastTargets,
                        firstFound = firstFound,
                        onFound = ::recordPeer
                    )
                }

                val tcpJob = if (enableTcpLanScan) {
                    launch {
                        discoverViaTcpLan(
                            port = udpPort,
                            firstFound = firstFound,
                            onFound = ::recordPeer
                        )
                    }
                } else {
                    null
                }

                // Exit shortly after the first peer responds so discovery feels instantaneous.
                val stopperJob = launch {
                    firstFound.await()
                    delay(EARLY_EXIT_AFTER_FOUND_MS)
                    udpJob.cancel()
                    tcpJob?.cancel()
                }

                udpJob.join()
                tcpJob?.join()
                stopperJob.cancel()
            }
        }
        found.values.sortedBy { "${it.ip}:${it.port}" }
    }

    internal suspend fun discoverViaTcpHosts(
        hosts: List<String>,
        port: Int,
        connectTimeoutMs: Int = TCP_ARP_CONNECT_TIMEOUT_MS,
        concurrency: Int = TCP_SWEEP_CONCURRENCY
    ): List<PhoneSyncPeer> = withContext(Dispatchers.IO) {
        if (hosts.isEmpty()) return@withContext emptyList()
        val sem = Semaphore(concurrency.coerceAtLeast(1))
        coroutineScope {
            hosts.map { ip ->
                async {
                    sem.withPermit {
                        probeTcpHost(ip, port, connectTimeoutMs)
                    }
                }
            }.awaitAll().filterNotNull()
        }
    }

    private suspend fun discoverViaTcpLan(
        port: Int,
        firstFound: CompletableDeferred<Unit>,
        onFound: (PhoneSyncPeer) -> Unit
    ) = coroutineScope {
        val localIps = TuyaTransport.findAllLocalLanIpv4s(includeEthAndWifiAlias = true)
        if (localIps.isEmpty()) return@coroutineScope
        val localIpSet = localIps.toSet()

        // 1. Instant ARP-table TCP probe (<30 ms when the phone is already on the LAN).
        val arpNeighbors = TuyaTransport.readArpLanNeighbors(excludeIps = localIpSet)
        val arpProbed = HashSet<String>(arpNeighbors.size + localIpSet.size)
        arpProbed.addAll(localIpSet)
        if (arpNeighbors.isNotEmpty()) {
            val arpSem = Semaphore(TCP_SWEEP_CONCURRENCY)
            arpNeighbors.map { ip ->
                arpProbed += ip
                launch {
                    arpSem.withPermit {
                        probeTcpHost(ip, port, TCP_ARP_CONNECT_TIMEOUT_MS)?.let(onFound)
                    }
                }
            }.forEach { it.join() }
        }
        if (firstFound.isCompleted || !isActive) return@coroutineScope

        // Give UDP a tiny head-start before sweeping the full /24 subnet.
        withTimeoutOrNull(TCP_SWEEP_HEADSTART_MS) { firstFound.await() }
        if (firstFound.isCompleted || !isActive) return@coroutineScope

        // 2. Parallel /24 TCP sweep across active LAN prefixes (bypasses UFW UDP conntrack drops).
        val prefixes = localIps.mapTo(LinkedHashSet()) { it.substringBeforeLast('.') }
        val sweepSem = Semaphore(TCP_SWEEP_CONCURRENCY)
        val jobs = ArrayList<kotlinx.coroutines.Job>(prefixes.size * 254)
        for (prefix in prefixes) {
            for (host in 1..254) {
                val ip = "$prefix.$host"
                if (ip in arpProbed) continue
                jobs += launch {
                    if (firstFound.isCompleted) return@launch
                    sweepSem.withPermit {
                        if (firstFound.isCompleted) return@withPermit
                        probeTcpHost(ip, port, TCP_SWEEP_CONNECT_TIMEOUT_MS)?.let(onFound)
                    }
                }
            }
        }
        jobs.forEach { it.join() }
    }

    private fun probeTcpHost(ip: String, port: Int, connectTimeoutMs: Int): PhoneSyncPeer? {
        val address = TuyaTransport.parseIpv4SocketAddress(ip, port) ?: InetSocketAddress(ip, port)
        val reachable = runCatching {
            Socket().use { sock ->
                sock.tcpNoDelay = true
                sock.connect(address, connectTimeoutMs)
            }
            true
        }.getOrDefault(false)
        if (!reachable) return null
        val body = httpGetText("http://$ip:$port/info", HTTP_INFO_READ_TIMEOUT_MS).getOrNull() ?: return null
        return parseInfoJson(body, fallbackIp = ip, fallbackPort = port)
    }

    private suspend fun discoverViaUdp(
        timeoutMs: Long,
        udpPort: Int,
        broadcastTargets: List<InetAddress>?,
        firstFound: CompletableDeferred<Unit>,
        onFound: (PhoneSyncPeer) -> Unit
    ) {
        val targets = broadcastTargets ?: resolveBroadcastTargets()
        if (targets.isEmpty()) return

        val probeBytes = DISCOVER_MAGIC.toByteArray(Charsets.UTF_8)
        val recvBuf = ByteArray(UDP_REPLY_BUF_SIZE)
        val recvPacket = DatagramPacket(recvBuf, recvBuf.size)
        val ctx = currentCoroutineContext()

        runCatching {
            DatagramSocket().use { socket ->
                val closeHandle = ctx.job.invokeOnCompletion { runCatching { socket.close() } }
                try {
                    socket.broadcast = true
                    socket.soTimeout = SOCKET_POLL_MS

                    val startMs = System.currentTimeMillis()
                    val deadlineMs = startMs + timeoutMs
                    var firstFoundAtMs = 0L
                    var nextPulseIndex = 0
                    val pulseOffsetsMs = longArrayOf(0L, 450L, 1_000L)

                    while (ctx.isActive && !socket.isClosed) {
                        val now = System.currentTimeMillis()
                        if (now >= deadlineMs) break
                        if (firstFound.isCompleted && firstFoundAtMs == 0L) {
                            firstFoundAtMs = now
                        }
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
                                onFound(peer)
                                if (firstFoundAtMs == 0L) {
                                    firstFoundAtMs = System.currentTimeMillis()
                                }
                            }
                        } catch (_: SocketTimeoutException) {
                            // Continue polling until deadline or early exit.
                        }
                    }
                } finally {
                    closeHandle.dispose()
                }
            }
        }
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
