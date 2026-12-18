package com.voltlite.app.protocol

import com.voltlite.app.model.TuyaProtocolVersion
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.HttpURLConnection
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.Socket
import java.net.URI
import javax.crypto.spec.SecretKeySpec

/**
 * Pre-computed 16-byte key bytes paired with cached JCA key specs (avoids per-packet cloning).
 */
internal class TuyaKeyMaterial(
    val keyBytes: ByteArray,
    val aesKey: SecretKeySpec,
    val hmacKey: SecretKeySpec
) {
    companion object {
        fun fromLocalKey(localKey: String): TuyaKeyMaterial =
            fromRawKey(localKey.toByteArray(Charsets.UTF_8).copyOf(TuyaTransport.LOCAL_KEY_LEN))

        fun fromRawKey(rawKey: ByteArray): TuyaKeyMaterial = TuyaKeyMaterial(
            keyBytes = rawKey,
            aesKey = TuyaCrypto.createAesKey(rawKey),
            hmacKey = TuyaCrypto.createHmacKey(rawKey)
        )
    }
}

/**
 * Shared low-latency socket, LAN IPv4, v3.4 session handshake, wake-burst, and HTTP utilities.
 */
internal object TuyaTransport {

    const val TUYA_TCP_PORT = 6668
    const val IPTOS_LOWDELAY = 0x10
    const val LOCAL_KEY_LEN = 16
    const val V34_NONCE_LEN = 16
    const val WAKE_BURST_COUNT = 3
    const val WAKE_BURST_SPACING_MS = 50L

    private const val V34_HANDSHAKE_BUF_SIZE = 2_048
    private const val MIN_PREFIX_TAIL = 3
    private const val PRIVATE_172_MIN = 16
    private const val PRIVATE_172_MAX = 31
    private val WAKE_BYTE = byteArrayOf(0x00)

    fun configureLowLatencySocket(socket: Socket, readTimeoutMs: Int) {
        socket.setPerformancePreferences(1, 2, 0)
        socket.tcpNoDelay = true
        // Avoid DSCP EF (0xb8) / SO_PRIORITY=6 — live ESP8266 bench showed WMM AC_VO tail spikes.
        runCatching { socket.trafficClass = IPTOS_LOWDELAY }
        socket.soTimeout = readTimeoutMs
    }

    fun openTuyaSocket(
        address: InetSocketAddress,
        connectTimeoutMs: Int,
        readTimeoutMs: Int
    ): Socket = Socket().apply {
        configureLowLatencySocket(this, readTimeoutMs)
        connect(address, connectTimeoutMs)
    }

    fun isPrivateLanIp(ip: String): Boolean {
        val trimmed = ip.trim()
        if (trimmed.isEmpty()) return false
        if (trimmed.startsWith("192.168.") || trimmed.startsWith("10.")) return true
        if (trimmed.startsWith("172.")) {
            val dotIdx = trimmed.indexOf('.', startIndex = 4)
            val endIdx = if (dotIdx > 4) dotIdx else trimmed.length
            val secondOctet = trimmed.substring(4, endIdx).toIntOrNull() ?: return false
            return secondOctet in PRIVATE_172_MIN..PRIVATE_172_MAX
        }
        return false
    }

    fun parseIpv4SocketAddress(ip: String, port: Int): InetSocketAddress? {
        val trimmed = ip.trim()
        val bytes = ByteArray(4)
        var part = 0
        var acc = 0
        var digits = 0
        for (i in trimmed.indices) {
            val ch = trimmed[i]
            when {
                ch == '.' -> {
                    if (digits == 0 || part >= 3 || acc > 255) return null
                    bytes[part++] = acc.toByte()
                    acc = 0
                    digits = 0
                }
                ch in '0'..'9' -> {
                    acc = acc * 10 + (ch - '0')
                    digits++
                    if (digits > 3 || acc > 255) return null
                }
                else -> return null
            }
        }
        if (digits == 0 || part != 3 || acc > 255) return null
        bytes[3] = acc.toByte()
        return runCatching { InetSocketAddress(InetAddress.getByAddress(bytes), port) }.getOrNull()
    }

    private val IGNORED_IFACE_PREFIXES = arrayOf(
        "tun", "tap", "wg", "ppp", "rmnet", "ccmni", "v4-",
        "docker", "virbr", "br-", "veth", "tailscale", "utun", "cni", "podman"
    )

    internal fun isIgnoredInterfaceName(name: String): Boolean {
        val lower = name.lowercase()
        return IGNORED_IFACE_PREFIXES.any { lower.startsWith(it) }
    }

    fun findLocalLanIpv4(includeEthAndWifiAlias: Boolean = false): String? =
        findAllLocalLanIpv4s(includeEthAndWifiAlias).firstOrNull()

    fun findAllLocalLanIpv4s(includeEthAndWifiAlias: Boolean = true): List<String> = runCatching {
        val interfaces = NetworkInterface.getNetworkInterfaces() ?: return@runCatching emptyList()
        val preferred = ArrayList<String>(2)
        val fallback = ArrayList<String>(2)
        for (iface in interfaces) {
            if (!iface.isUp || iface.isLoopback || iface.isPointToPoint || iface.isVirtual) continue
            val name = iface.name.lowercase()
            if (isIgnoredInterfaceName(name)) continue
            val isPreferred = name.startsWith("wlan") || name.startsWith("wlp") ||
                (includeEthAndWifiAlias && (
                    name.startsWith("wifi") ||
                        name.startsWith("eth") ||
                        name.startsWith("enp") ||
                        name.startsWith("eno") ||
                        name.startsWith("ens")
                    ))
            for (addr in iface.inetAddresses) {
                if (addr !is Inet4Address || addr.isLoopbackAddress) continue
                val host = addr.hostAddress ?: continue
                if (!isPrivateLanIp(host)) continue
                if (isPreferred) {
                    if (host !in preferred) preferred += host
                } else {
                    if (host !in fallback) fallback += host
                }
            }
        }
        if (preferred.isEmpty()) fallback else preferred + fallback.filterNot { it in preferred }
    }.getOrElse { emptyList() }

    /**
     * Reads complete LAN IPv4 entries from Linux/Android `/proc/net/arp` (<1 ms, zero subprocesses).
     * Used to prioritize known active LAN hosts before sweeping an entire `/24` subnet.
     */
    fun readArpLanNeighbors(
        excludeIps: Set<String> = emptySet(),
        arpFile: File = File("/proc/net/arp")
    ): List<String> = runCatching {
        if (!arpFile.canRead()) return@runCatching emptyList()
        parseArpTable(arpFile.readText(), excludeIps)
    }.getOrElse { emptyList() }

    internal fun parseArpTable(content: String, excludeIps: Set<String> = emptySet()): List<String> {
        val result = LinkedHashSet<String>()
        var firstLine = true
        for (rawLine in content.lineSequence()) {
            if (firstLine) {
                firstLine = false
                if (rawLine.startsWith("IP", ignoreCase = true)) continue
            }
            val line = rawLine.trim()
            if (line.isEmpty()) continue
            val cols = line.split(ARP_WHITESPACE_REGEX)
            if (cols.size < 3) continue
            val ip = cols[0]
            val flags = cols[2]
            if (flags == "0x0") continue
            if (ip !in excludeIps && isPrivateLanIp(ip)) {
                result += ip
            }
        }
        return result.toList()
    }

    private val ARP_WHITESPACE_REGEX = Regex("\\s+")

    fun compactOrTrimGarbage(readBuf: ByteArray, len: Int): Int {
        for (i in 1..len - 4) {
            if (TuyaPacket.readIntBE(readBuf, i) == TuyaPacket.PREFIX) {
                val kept = len - i
                System.arraycopy(readBuf, i, readBuf, 0, kept)
                return kept
            }
        }
        if (len >= MIN_PREFIX_TAIL) {
            System.arraycopy(readBuf, len - MIN_PREFIX_TAIL, readBuf, 0, MIN_PREFIX_TAIL)
            return MIN_PREFIX_TAIL
        }
        return 0
    }

    fun readOneCompleteFrameBounds(input: InputStream, buf: ByteArray, maxReads: Int = 3): Long {
        var filled = 0
        repeat(maxReads) {
            if (filled >= buf.size) return -1L
            val n = input.read(buf, filled, buf.size - filled)
            if (n <= 0) return -1L
            filled += n
            val bounds = TuyaPacket.findCompleteFrameBounds(buf, filled)
            if (bounds >= 0L) return bounds
        }
        return -1L
    }

    fun negotiateV34SessionKey(
        input: InputStream,
        out: OutputStream,
        baseKeys: TuyaKeyMaterial,
        nextSeq: () -> Int
    ): TuyaKeyMaterial {
        val localNonce = ByteArray(V34_NONCE_LEN).also { TuyaCrypto.secureRandom.nextBytes(it) }
        out.write(
            TuyaPacket.encodeV34(
                nextSeq(),
                TuyaPacket.CMD_SESS_KEY_NEG_START,
                localNonce,
                baseKeys.aesKey,
                baseKeys.hmacKey
            )
        )
        out.flush()

        val buf = ByteArray(V34_HANDSHAKE_BUF_SIZE)
        var len = 0
        var remoteNonce: ByteArray? = null
        while (remoteNonce == null) {
            if (len >= buf.size) len = compactOrTrimGarbage(buf, len)
            val n = input.read(buf, len, buf.size - len)
            if (n <= 0) error("Négociation 3.4 interrompue")
            len += n
            while (len >= TuyaPacket.HEADER_SIZE) {
                val bounds = TuyaPacket.findCompleteFrameBounds(buf, len)
                if (bounds < 0L) break
                val start = TuyaPacket.boundsStart(bounds)
                val totalLen = TuyaPacket.boundsLength(bounds)
                val decoded = TuyaPacket.decode(
                    frame = buf,
                    offset = start,
                    frameLength = totalLen,
                    version = TuyaProtocolVersion.V3_4,
                    aesKeySpec = baseKeys.aesKey,
                    hmacKeySpec = baseKeys.hmacKey
                )
                len = consumePrefix(buf, len, start + totalLen)
                if (decoded.cmd == TuyaPacket.CMD_SESS_KEY_NEG_RESP &&
                    decoded.rawPayload.size >= V34_NONCE_LEN
                ) {
                    remoteNonce = decoded.rawPayload.copyOfRange(0, V34_NONCE_LEN)
                    break
                }
            }
        }

        val rNonce = remoteNonce
        val finishPayload = TuyaCrypto.hmacSha256(rNonce, 0, V34_NONCE_LEN, baseKeys.hmacKey)
        out.write(
            TuyaPacket.encodeV34(
                nextSeq(),
                TuyaPacket.CMD_SESS_KEY_NEG_FINISH,
                finishPayload,
                baseKeys.aesKey,
                baseKeys.hmacKey
            )
        )
        out.flush()

        val xored = ByteArray(V34_NONCE_LEN) { i ->
            (localNonce[i].toInt() xor rNonce[i].toInt()).toByte()
        }
        val sessionKey = TuyaCrypto.aesEcbEncrypt(xored, baseKeys.aesKey).copyOfRange(0, LOCAL_KEY_LEN)
        return TuyaKeyMaterial.fromRawKey(sessionKey)
    }

    fun consumePrefix(buf: ByteArray, currentLen: Int, endOffset: Int): Int {
        val remaining = currentLen - endOffset
        if (remaining > 0) {
            System.arraycopy(buf, endOffset, buf, 0, remaining)
        }
        return remaining
    }

    /**
     * Strictly finite, on-demand 3x 1-byte UDP burst to pull a sleeping ESP8266 radio out of
     * DTIM sleep without holding TCP port 6668. Never loops continuously.
     */
    suspend fun sendOneShotUdpWakeBurst(
        target: InetSocketAddress,
        spacingMs: Long = WAKE_BURST_SPACING_MS,
        shouldContinue: () -> Boolean
    ) {
        try {
            DatagramSocket().use { udp ->
                runCatching { udp.trafficClass = IPTOS_LOWDELAY }
                val pkt = DatagramPacket(WAKE_BYTE, 1, target)
                for (i in 0 until WAKE_BURST_COUNT) {
                    if (!shouldContinue()) break
                    udp.send(pkt)
                    if (i + 1 < WAKE_BURST_COUNT) delay(spacingMs)
                }
            }
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            // Best-effort radio wake; TCP burst proceeds independently.
        }
    }

    fun executeHttpRequest(
        method: String,
        urlStr: String,
        headers: Map<String, String>,
        body: String? = null,
        timeoutMs: Int
    ): String {
        val conn = (URI(urlStr).toURL().openConnection() as HttpURLConnection).apply {
            requestMethod = method
            connectTimeout = timeoutMs
            readTimeout = timeoutMs
            headers.forEach { (k, v) -> setRequestProperty(k, v) }
            if (body != null) {
                doOutput = true
                setRequestProperty("Content-Type", "application/json")
                outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
            }
        }
        return try {
            val stream = if (conn.responseCode in 200..299) conn.inputStream else conn.errorStream
            stream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() } ?: ""
        } finally {
            conn.disconnect()
        }
    }
}
