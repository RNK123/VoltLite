package com.voltlite.app.protocol

import com.voltlite.app.model.DiscoveredTuyaDevice
import com.voltlite.app.model.TuyaProtocolVersion
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetSocketAddress
import java.net.Socket
import java.net.SocketTimeoutException
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

object TuyaLanDiscovery {

    private const val PREFIX_V35 = 0x00006699
    private const val UDP_PORT_PLAIN = 6666
    private const val UDP_PORT_ENCRYPTED = 6667
    private const val UDP_READ_TIMEOUT_MS = 1_200
    private const val UDP_BUFFER_SIZE = 2_048
    private const val MIN_UDP_FRAME_SIZE = 24
    private const val UDP_HEADER_NO_RC = TuyaPacket.HEADER_SIZE
    private const val UDP_HEADER_WITH_RC = TuyaPacket.HEADER_SIZE + TuyaPacket.RETURN_CODE_SIZE
    private const val AES_BLOCK_SIZE = 16
    private const val PROBE_CONCURRENCY = 64
    private const val PROBE_CONNECT_TIMEOUT_MS = 220
    private const val VERIFY_CONNECT_TIMEOUT_MS = 650
    private const val VERIFY_READ_TIMEOUT_MS = 1_000
    private const val V35_MIN_FRAME_SIZE = 40
    private const val V35_AAD_OFFSET = 4
    private const val V35_AAD_LEN = 14
    private const val V35_IV_OFFSET = 18
    private const val V35_IV_LEN = 12
    private const val V35_CIPHER_OFFSET = 30
    private const val V35_OVERHEAD = V35_CIPHER_OFFSET + 4 // header + 4-byte suffix
    private const val MILLIS_PER_SECOND = 1_000L

    fun discover(acquireMulticastLock: () -> AutoCloseable = { AutoCloseable {} }): Flow<DiscoveredTuyaDevice> = callbackFlow {
        val multicastLock = runCatching { acquireMulticastLock() }.getOrNull()
        val closed = AtomicBoolean(false)
        val sockets = CopyOnWriteArrayList<DatagramSocket>()

        fun startListener(port: Int, encrypted: Boolean) = launch(Dispatchers.IO) {
            var socket: DatagramSocket? = null
            try {
                socket = DatagramSocket(null).apply {
                    reuseAddress = true
                    broadcast = true
                    soTimeout = UDP_READ_TIMEOUT_MS
                    bind(InetSocketAddress(port))
                }
                if (closed.get()) return@launch
                sockets += socket
                val buffer = ByteArray(UDP_BUFFER_SIZE)
                val packet = DatagramPacket(buffer, buffer.size)
                while (isActive && !closed.get() && !socket.isClosed) {
                    packet.length = buffer.size
                    try {
                        socket.receive(packet)
                        parseUdpFrame(
                            data = packet.data,
                            dataLength = packet.length,
                            encrypted = encrypted,
                            fallbackIp = packet.address?.hostAddress
                        )?.let { trySend(it) }
                    } catch (_: SocketTimeoutException) {
                        // Continue listening
                    }
                }
            } catch (_: Exception) {
                // Socket closed or port unavailable
            } finally {
                socket?.let {
                    sockets.remove(it)
                    runCatching { it.close() }
                }
            }
        }

        val jobPlain = startListener(UDP_PORT_PLAIN, encrypted = false)
        val jobEncrypted = startListener(UDP_PORT_ENCRYPTED, encrypted = true)

        awaitClose {
            closed.set(true)
            sockets.forEach { runCatching { it.close() } }
            sockets.clear()
            jobPlain.cancel()
            jobEncrypted.cancel()
            runCatching { multicastLock?.close() }
        }
    }

    internal fun parseUdpFrame(
        data: ByteArray,
        encrypted: Boolean,
        fallbackIp: String?
    ): DiscoveredTuyaDevice? = parseUdpFrame(data, data.size, encrypted, fallbackIp)

    internal fun parseUdpFrame(
        data: ByteArray,
        dataLength: Int,
        encrypted: Boolean,
        fallbackIp: String?
    ): DiscoveredTuyaDevice? {
        if (dataLength < MIN_UDP_FRAME_SIZE) return null
        val prefix = TuyaPacket.readIntBE(data, 0)
        if (prefix == PREFIX_V35) return parseV35UdpFrame(data, dataLength, fallbackIp)
        if (prefix != TuyaPacket.PREFIX) return null

        val length = TuyaPacket.readIntBE(data, TuyaPacket.LENGTH_FIELD_OFFSET)
        if (length < TuyaPacket.CRC_FOOTER_SIZE || length > dataLength - TuyaPacket.HEADER_SIZE) return null

        val payloadEnd = TuyaPacket.HEADER_SIZE + length - TuyaPacket.CRC_FOOTER_SIZE
        if (payloadEnd <= UDP_HEADER_NO_RC) return null

        val preferNoRc = encrypted &&
            (payloadEnd - UDP_HEADER_NO_RC) % AES_BLOCK_SIZE == 0 &&
            (payloadEnd - UDP_HEADER_WITH_RC) % AES_BLOCK_SIZE != 0
        val firstStart = if (preferNoRc) UDP_HEADER_NO_RC else UDP_HEADER_WITH_RC
        val secondStart = if (preferNoRc) UDP_HEADER_WITH_RC else UDP_HEADER_NO_RC

        for (attempt in 0..1) {
            val start = if (attempt == 0) firstStart else secondStart
            val payloadLen = payloadEnd - start
            if (payloadLen <= 0) continue
            val text = if (encrypted) {
                val plain = runCatching {
                    TuyaCrypto.aesEcbDecrypt(data, start, payloadLen, TuyaCrypto.UDP_BROADCAST_KEY_SPEC)
                }.getOrNull() ?: continue
                TuyaJsonCodec.trimAsciiJson(plain, 0, plain.size) ?: continue
            } else {
                TuyaJsonCodec.trimAsciiJson(data, start, payloadEnd) ?: continue
            }
            parseDiscoveredJson(text, fallbackIp, defaultVersion = "3.3")?.let { return it }
        }
        return null
    }

    suspend fun probeLanPort6668(): List<String> = coroutineScope {
        val localIps = TuyaTransport.findAllLocalLanIpv4s(includeEthAndWifiAlias = true)
        if (localIps.isEmpty()) return@coroutineScope emptyList()
        val localIpSet = localIps.toSet()

        // Prioritize known ARP neighbors first, then sweep remaining /24 hosts using numeric IPs (zero DNS).
        val targets = LinkedHashSet<String>(256)
        targets.addAll(TuyaTransport.readArpLanNeighbors(excludeIps = localIpSet))
        for (localIp in localIps) {
            val prefix = localIp.substringBeforeLast('.')
            for (host in 1..254) {
                val ip = "$prefix.$host"
                if (ip !in localIpSet) targets += ip
            }
        }

        val semaphore = Semaphore(PROBE_CONCURRENCY)
        targets.map { target ->
            async(Dispatchers.IO) {
                val addr = TuyaTransport.parseIpv4SocketAddress(target, TuyaTransport.TUYA_TCP_PORT)
                    ?: return@async null
                semaphore.withPermit {
                    runCatching {
                        Socket().use { sock ->
                            sock.tcpNoDelay = true
                            sock.connect(addr, PROBE_CONNECT_TIMEOUT_MS)
                        }
                        target
                    }.getOrNull()
                }
            }
        }.awaitAll().filterNotNull()
    }

    suspend fun verifyDeviceAtIp(
        ip: String,
        deviceId: String,
        localKey: String,
        preferredVersion: TuyaProtocolVersion? = null
    ): TuyaProtocolVersion? = withContext(Dispatchers.IO) {
        if (localKey.length < TuyaTransport.LOCAL_KEY_LEN) return@withContext null
        val address = TuyaTransport.parseIpv4SocketAddress(ip, TuyaTransport.TUYA_TCP_PORT)
            ?: InetSocketAddress(ip, TuyaTransport.TUYA_TCP_PORT)
        val keys = TuyaKeyMaterial.fromLocalKey(localKey)
        val order = buildVersionProbeOrder(preferredVersion)
        for (version in order) {
            val matched = when (version) {
                TuyaProtocolVersion.V3_3 -> tryQueryV33(address, deviceId, keys)
                TuyaProtocolVersion.V3_4 -> tryQueryV34(address, deviceId, keys)
                TuyaProtocolVersion.V3_1 -> tryQueryV31(address, deviceId, keys)
            }
            if (matched) return@withContext version
        }
        null
    }

    internal fun buildVersionProbeOrder(preferred: TuyaProtocolVersion?): List<TuyaProtocolVersion> {
        val defaults = listOf(
            TuyaProtocolVersion.V3_3,
            TuyaProtocolVersion.V3_4,
            TuyaProtocolVersion.V3_1
        )
        if (preferred == null) return defaults
        return buildList(3) {
            add(preferred)
            for (v in defaults) {
                if (v != preferred) add(v)
            }
        }
    }

    private fun tryQueryV31(address: InetSocketAddress, deviceId: String, keys: TuyaKeyMaterial): Boolean =
        probeSingleFrame(
            address = address,
            version = TuyaProtocolVersion.V3_1,
            keys = keys,
            frame = TuyaPacket.encodeV31(
                seqNo = 1,
                cmd = TuyaPacket.CMD_DP_QUERY,
                payload = TuyaJsonCodec.buildV31QueryJson(deviceId).toByteArray(Charsets.UTF_8),
                key = keys.keyBytes,
                aesKeySpec = keys.aesKey
            )
        ) { decoded ->
            val jsonText = decoded.jsonText
            if (jsonText == null || decoded.returnCode != 0) {
                false
            } else {
                val respDevId = TuyaJsonCodec.extractDevId(jsonText)
                respDevId == null || respDevId == deviceId
            }
        }

    private fun tryQueryV33(address: InetSocketAddress, deviceId: String, keys: TuyaKeyMaterial): Boolean =
        probeSingleFrame(
            address = address,
            version = TuyaProtocolVersion.V3_3,
            keys = keys,
            frame = TuyaPacket.encodeV33(
                seqNo = 1,
                cmd = TuyaPacket.CMD_DP_QUERY,
                payload = TuyaJsonCodec.buildQueryJson(deviceId, System.currentTimeMillis() / MILLIS_PER_SECOND)
                    .toByteArray(Charsets.UTF_8),
                aesKeySpec = keys.aesKey
            )
        ) { decoded -> decoded.jsonText != null }

    private inline fun probeSingleFrame(
        address: InetSocketAddress,
        version: TuyaProtocolVersion,
        keys: TuyaKeyMaterial,
        frame: ByteArray,
        validate: (DecodedPacket) -> Boolean
    ): Boolean = runCatching {
        TuyaTransport.openTuyaSocket(address, VERIFY_CONNECT_TIMEOUT_MS, VERIFY_READ_TIMEOUT_MS).use { sock ->
            val out = sock.getOutputStream()
            out.write(frame)
            out.flush()
            val buf = ByteArray(UDP_BUFFER_SIZE)
            val bounds = TuyaTransport.readOneCompleteFrameBounds(sock.getInputStream(), buf)
            if (bounds < 0L) return@runCatching false
            val decoded = TuyaPacket.decode(
                buf,
                TuyaPacket.boundsStart(bounds),
                TuyaPacket.boundsLength(bounds),
                version,
                keys.aesKey
            )
            validate(decoded)
        }
    }.getOrDefault(false)

    private fun tryQueryV34(address: InetSocketAddress, deviceId: String, baseKeys: TuyaKeyMaterial): Boolean =
        runCatching {
            TuyaTransport.openTuyaSocket(address, VERIFY_CONNECT_TIMEOUT_MS, VERIFY_READ_TIMEOUT_MS).use { sock ->
                val input = sock.getInputStream()
                val out = sock.getOutputStream()
                val seq = AtomicInteger(1)
                val sessKeys = TuyaTransport.negotiateV34SessionKey(input, out, baseKeys) { seq.getAndIncrement() }
                val query = TuyaJsonCodec.buildQueryJson(deviceId, System.currentTimeMillis() / MILLIS_PER_SECOND)
                out.write(
                    TuyaPacket.encodeV34(
                        seq.getAndIncrement(),
                        TuyaPacket.CMD_DP_QUERY_NEW,
                        query.toByteArray(Charsets.UTF_8),
                        sessKeys.aesKey,
                        sessKeys.hmacKey
                    )
                )
                out.flush()
                val buf = ByteArray(UDP_BUFFER_SIZE)
                val bounds = TuyaTransport.readOneCompleteFrameBounds(input, buf)
                if (bounds < 0L) return@runCatching false
                val decoded = TuyaPacket.decode(
                    buf,
                    TuyaPacket.boundsStart(bounds),
                    TuyaPacket.boundsLength(bounds),
                    TuyaProtocolVersion.V3_4,
                    sessKeys.aesKey,
                    sessKeys.hmacKey
                )
                decoded.jsonText != null
            }
        }.getOrDefault(false)

    private fun parseV35UdpFrame(
        data: ByteArray,
        dataLength: Int,
        fallbackIp: String?
    ): DiscoveredTuyaDevice? {
        if (dataLength < V35_MIN_FRAME_SIZE) return null
        return runCatching {
            val plain = TuyaCrypto.aesGcmDecrypt(
                cipherAndTag = data,
                offset = V35_CIPHER_OFFSET,
                length = dataLength - V35_OVERHEAD,
                keySpec = TuyaCrypto.UDP_BROADCAST_KEY_SPEC,
                iv = data,
                ivOffset = V35_IV_OFFSET,
                ivLength = V35_IV_LEN,
                aad = data,
                aadOffset = V35_AAD_OFFSET,
                aadLength = V35_AAD_LEN
            )
            val start = if (plain.size > TuyaPacket.RETURN_CODE_SIZE && plain[0].toInt() == 0 && plain[1].toInt() == 0) {
                TuyaPacket.RETURN_CODE_SIZE
            } else {
                0
            }
            val text = TuyaJsonCodec.trimAsciiJson(plain, start, plain.size) ?: return@runCatching null
            parseDiscoveredJson(text, fallbackIp, defaultVersion = "3.5")
        }.getOrNull()
    }

    private fun parseDiscoveredJson(
        text: String,
        fallbackIp: String?,
        defaultVersion: String
    ): DiscoveredTuyaDevice? = runCatching {
        val obj = SharedProtocolJson.parseToJsonElement(text).jsonObject
        val ip = obj["ip"]?.jsonPrimitive?.content ?: fallbackIp ?: return@runCatching null
        val gwId = obj["gwId"]?.jsonPrimitive?.content ?: return@runCatching null
        DiscoveredTuyaDevice(
            ip = ip,
            gwId = gwId,
            productKey = obj["productKey"]?.jsonPrimitive?.content.orEmpty(),
            version = obj["version"]?.jsonPrimitive?.content ?: defaultVersion,
            lastSeenMs = System.currentTimeMillis()
        )
    }.getOrNull()
}
