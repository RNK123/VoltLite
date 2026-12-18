package com.voltlite.app.protocol

import androidx.compose.runtime.Immutable
import com.voltlite.app.model.ChannelConfig
import com.voltlite.app.model.DeviceType
import com.voltlite.app.model.DiscoveredTuyaDevice
import com.voltlite.app.util.DiagnosticLog
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.channelFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.SocketTimeoutException
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import java.util.zip.CRC32

enum class PairingMode {
    AP,
    EZ
}

enum class PairingPhase {
    IDLE,
    PREPARING_TOKEN,
    WAITING_FOR_HOTSPOT,
    SENDING_WIFI,
    WAITING_FOR_ACTIVATION,
    SUCCESS,
    ERROR
}

enum class PairingEvent {
    START_TOKEN,
    TOKEN_READY_AP_WAIT,
    HOTSPOT_DETECTED,
    TOKEN_READY_SEND,
    WIFI_SENT_OR_ACKED,
    DEVICE_FOUND,
    FAILED,
    RESET
}

@Immutable
data class PairedDeviceResult(
    val smartLifeDevice: SmartLifeImportedDevice? = null,
    val discoveredDevice: DiscoveredTuyaDevice? = null
) {
    val deviceId: String
        get() = smartLifeDevice?.id ?: discoveredDevice?.gwId.orEmpty()

    val displayName: String
        get() = smartLifeDevice?.name?.takeIf { it.isNotBlank() }
            ?: "Appareil Tuya ${deviceId.takeLast(4).ifEmpty { "Nouveau" }}"

    val ip: String
        get() = discoveredDevice?.ip?.takeIf { it.isNotBlank() }
            ?: smartLifeDevice?.lanIp.orEmpty()

    val localKey: String
        get() = smartLifeDevice?.localKey.orEmpty()

    val suggestedRoom: String
        get() = smartLifeDevice?.roomName?.takeIf { it.isNotBlank() } ?: "Maison"

    val channels: List<ChannelConfig>
        get() = smartLifeDevice?.channels?.takeIf { it.isNotEmpty() }
            ?: listOf(ChannelConfig(dpId = 1, name = "Principal", commandCode = "switch_1"))

    val suggestedType: DeviceType
        get() = if (smartLifeDevice != null) {
            SmartLifeImporter.mapCategoryToDeviceType(
                category = smartLifeDevice.category,
                switchChannels = smartLifeDevice.channels.map { it.dpId }
            )
        } else {
            DeviceType.SMART_PLUG
        }
}

@Immutable
data class PairingState(
    val mode: PairingMode = PairingMode.AP,
    val phase: PairingPhase = PairingPhase.IDLE,
    val statusMessage: String = "",
    val errorMessage: String? = null,
    val detectedGatewayIp: String? = null,
    val packetsSent: Int = 0,
    val apAckReceived: Boolean = false,
    val result: PairedDeviceResult? = null
)

data class ProvisioningRequest(
    val mode: PairingMode,
    val ssid: String,
    val password: String,
    val smartLifeToken: SmartLifeTokenInfo? = null,
    val homeId: Long? = null,
    val manualToken: String? = null,
    val existingDeviceIds: Set<String> = emptySet(),
    val apSendDurationMs: Long = 15_000L,
    val ezTimeoutMs: Long = 60_000L,
    val activationTimeoutMs: Long = 75_000L
)

object TuyaWifiProvisioner {

    private const val TAG = "TuyaWifiProvisioner"

    const val AP_UDP_PORT = 6669
    const val AP_CMD_CONFIG = 0x00000001
    const val EZ_UDP_PORT = 30011
    const val EZ_BROADCAST_ADDRESS = "255.255.255.255"

    private const val PACKET_PREFIX = 0x000055AA
    private const val PACKET_SUFFIX = 0x0000AA55
    private const val HEADER_SIZE = 16
    private const val FOOTER_SIZE = 8
    private const val MIN_ACK_SIZE = HEADER_SIZE + FOOTER_SIZE

    private const val AP_SEND_INTERVAL_MS = 500L
    private const val AP_ACK_SOCKET_TIMEOUT_MS = 250
    private const val EZ_INTER_PACKET_DELAY_MS = 4L
    private const val EZ_CYCLE_PAUSE_MS = 40L
    private const val POLL_INTERVAL_MS = 3_000L
    private const val CMD_TIMEOUT_MS = 1_500L

    private const val AP_PREFIX_175 = "192.168.175."
    private const val AP_PREFIX_176 = "192.168.176."
    private const val AP_GATEWAY_175 = "192.168.175.1"
    private const val AP_GATEWAY_176 = "192.168.176.1"

    val DEFAULT_AP_TARGETS: List<String> = listOf(
        AP_GATEWAY_175,
        AP_GATEWAY_176,
        EZ_BROADCAST_ADDRESS
    )

    val EZ_PREAMBLE_LENGTHS: IntArray = intArrayOf(1, 3, 6, 10)

    fun nextPhase(current: PairingPhase, event: PairingEvent): PairingPhase = when (event) {
        PairingEvent.RESET -> PairingPhase.IDLE
        PairingEvent.FAILED -> PairingPhase.ERROR
        PairingEvent.DEVICE_FOUND -> PairingPhase.SUCCESS
        PairingEvent.START_TOKEN -> PairingPhase.PREPARING_TOKEN
        PairingEvent.TOKEN_READY_AP_WAIT -> PairingPhase.WAITING_FOR_HOTSPOT
        PairingEvent.HOTSPOT_DETECTED,
        PairingEvent.TOKEN_READY_SEND -> PairingPhase.SENDING_WIFI
        PairingEvent.WIFI_SENT_OR_ACKED -> when (current) {
            PairingPhase.SENDING_WIFI,
            PairingPhase.WAITING_FOR_HOTSPOT,
            PairingPhase.WAITING_FOR_ACTIVATION -> PairingPhase.WAITING_FOR_ACTIVATION
            else -> current
        }
    }

    fun escapeJsonString(raw: String): String {
        val sb = StringBuilder(raw.length + 8)
        for (ch in raw) {
            when (ch) {
                '\\' -> sb.append("\\\\")
                '"' -> sb.append("\\\"")
                '\b' -> sb.append("\\b")
                '\u000C' -> sb.append("\\f")
                '\n' -> sb.append("\\n")
                '\r' -> sb.append("\\r")
                '\t' -> sb.append("\\t")
                else -> if (ch.code < 0x20) {
                    sb.append("\\u%04x".format(ch.code))
                } else {
                    sb.append(ch)
                }
            }
        }
        return sb.toString()
    }

    fun buildApConfigJson(ssid: String, password: String, token: String): String =
        """{"ssid":"${escapeJsonString(ssid)}","passwd":"${escapeJsonString(password)}","token":"${escapeJsonString(token)}"}"""

    fun buildApConfigPacket(
        ssid: String,
        password: String,
        token: String,
        seqNo: Int = 1
    ): ByteArray {
        val payload = buildApConfigJson(ssid, password, token).toByteArray(Charsets.UTF_8)
        val totalLen = HEADER_SIZE + payload.size + FOOTER_SIZE
        val frame = ByteArray(totalLen)
        writeIntBE(frame, 0, PACKET_PREFIX)
        writeIntBE(frame, 4, seqNo)
        writeIntBE(frame, 8, AP_CMD_CONFIG)
        writeIntBE(frame, 12, payload.size + FOOTER_SIZE)
        System.arraycopy(payload, 0, frame, HEADER_SIZE, payload.size)

        val crc = CRC32()
        crc.update(frame, 0, HEADER_SIZE + payload.size)
        val crcOffset = HEADER_SIZE + payload.size
        writeIntBE(frame, crcOffset, crc.value.toInt())
        writeIntBE(frame, crcOffset + 4, PACKET_SUFFIX)
        return frame
    }

    fun isApAckPacket(data: ByteArray, length: Int = data.size): Boolean {
        if (length < MIN_ACK_SIZE || length > data.size) return false
        if (readIntBE(data, 0) != PACKET_PREFIX) return false
        val bodyLen = readIntBE(data, 12)
        if (bodyLen < FOOTER_SIZE || HEADER_SIZE + bodyLen > length) return false
        val suffixOffset = HEADER_SIZE + bodyLen - 4
        return readIntBE(data, suffixOffset) == PACKET_SUFFIX
    }

    fun crc8(data: ByteArray): Int {
        var crc = 0
        for (byte in data) {
            var current = byte.toInt() and 0xFF
            for (bit in 0 until 8) {
                val mix = (crc xor current) and 0x01
                crc = crc ushr 1
                if (mix != 0) {
                    crc = crc xor 0x8C
                }
                current = current ushr 1
            }
        }
        return crc and 0xFF
    }

    fun buildEzPayloadBytes(ssid: String, password: String, token: String): ByteArray {
        val passwdBytes = password.toByteArray(Charsets.UTF_8)
        val tokenBytes = token.toByteArray(Charsets.UTF_8)
        val ssidBytes = ssid.toByteArray(Charsets.UTF_8)
        require(passwdBytes.size <= 0xFF) { "Mot de passe Wi-Fi trop long (max 255 octets)." }
        require(tokenBytes.size <= 0xFF) { "Jeton d'appairage trop long (max 255 octets)." }
        val total = 1 + passwdBytes.size + 1 + tokenBytes.size + ssidBytes.size
        val out = ByteArray(total)
        var pos = 0
        out[pos++] = passwdBytes.size.toByte()
        System.arraycopy(passwdBytes, 0, out, pos, passwdBytes.size)
        pos += passwdBytes.size
        out[pos++] = tokenBytes.size.toByte()
        System.arraycopy(tokenBytes, 0, out, pos, tokenBytes.size)
        pos += tokenBytes.size
        System.arraycopy(ssidBytes, 0, out, pos, ssidBytes.size)
        return out
    }

    fun buildEzPacketLengths(ssid: String, password: String, token: String): IntArray {
        val raw = buildEzPayloadBytes(ssid, password, token)
        val totalLen = raw.size
        require(totalLen <= 0xFF) {
            "Données Wi-Fi + jeton trop longues pour le mode EZ (max 255 octets)."
        }
        val lenCrc = crc8(byteArrayOf(totalLen.toByte()))

        val blockCount = (raw.size + 3) / 4
        val result = IntArray(EZ_PREAMBLE_LENGTHS.size + 4 + blockCount * 6)
        var idx = 0

        for (p in EZ_PREAMBLE_LENGTHS) {
            result[idx++] = p
        }

        // Total payload length + CRC8 nibble-framed header
        result[idx++] = 0x10 or ((totalLen ushr 4) and 0x0F)
        result[idx++] = 0x20 or (totalLen and 0x0F)
        result[idx++] = 0x30 or ((lenCrc ushr 4) and 0x0F)
        result[idx++] = 0x40 or (lenCrc and 0x0F)

        val blockBuf = ByteArray(5)
        for (seq in 0 until blockCount) {
            val base = seq * 4
            val b0 = if (base < raw.size) raw[base] else 0
            val b1 = if (base + 1 < raw.size) raw[base + 1] else 0
            val b2 = if (base + 2 < raw.size) raw[base + 2] else 0
            val b3 = if (base + 3 < raw.size) raw[base + 3] else 0
            blockBuf[0] = seq.toByte()
            blockBuf[1] = b0
            blockBuf[2] = b1
            blockBuf[3] = b2
            blockBuf[4] = b3
            val blockCrc = crc8(blockBuf)

            result[idx++] = 0x80 or (blockCrc and 0x7F)
            result[idx++] = 0x80 or (seq and 0x7F)
            result[idx++] = 0x100 or (b0.toInt() and 0xFF)
            result[idx++] = 0x100 or (b1.toInt() and 0xFF)
            result[idx++] = 0x100 or (b2.toInt() and 0xFF)
            result[idx++] = 0x100 or (b3.toInt() and 0xFF)
        }
        return result
    }

    fun detectDeviceApGateway(interfaceAddresses: List<String>? = null): String? {
        val addresses = interfaceAddresses ?: collectActiveIpv4Addresses()
        for (addr in addresses) {
            if (addr.startsWith(AP_PREFIX_175)) return AP_GATEWAY_175
            if (addr.startsWith(AP_PREFIX_176)) return AP_GATEWAY_176
        }
        return null
    }

    fun detectCurrentSsidHint(): String? {
        val vmName = System.getProperty("java.vm.name").orEmpty()
        if (vmName.contains("Dalvik", ignoreCase = true) || vmName.contains("ART", ignoreCase = true)) {
            return null
        }
        val nmcli = runShortCommand(listOf("nmcli", "-t", "-f", "active,ssid", "dev", "wifi"))
        if (nmcli != null) {
            val activeLine = nmcli.lineSequence().firstOrNull { it.startsWith("yes:") }
            val ssid = activeLine?.removePrefix("yes:")?.trim()
            if (!ssid.isNullOrEmpty() && !ssid.startsWith("SmartLife-") && !ssid.startsWith("SL-")) {
                return ssid
            }
        }
        val iwgetid = runShortCommand(listOf("iwgetid", "-r"))?.trim()
        if (!iwgetid.isNullOrEmpty() && !iwgetid.startsWith("SmartLife-") && !iwgetid.startsWith("SL-")) {
            return iwgetid
        }
        return null
    }

    fun provision(
        request: ProvisioningRequest,
        acquireMulticastLock: () -> AutoCloseable = { AutoCloseable {} }
    ): Flow<PairingState> = channelFlow {
        val ssid = request.ssid.trim()
        if (ssid.isEmpty()) {
            send(
                PairingState(
                    mode = request.mode,
                    phase = PairingPhase.ERROR,
                    errorMessage = "Veuillez saisir le nom du réseau Wi-Fi 2,4 GHz (SSID)."
                )
            )
            return@channelFlow
        }

        // Step 1: Prepare pairing token
        var phase = nextPhase(PairingPhase.IDLE, PairingEvent.START_TOKEN)
        send(
            PairingState(
                mode = request.mode,
                phase = phase,
                statusMessage = "Préparation du jeton d'appairage…"
            )
        )

        val compositeToken: String
        val rawTokenForPolling: String
        val resolvedHomeId: Long

        val manual = request.manualToken?.trim().orEmpty()
        if (manual.isNotEmpty()) {
            compositeToken = manual
            rawTokenForPolling = manual
            resolvedHomeId = request.homeId ?: 0L
        } else {
            val slToken = request.smartLifeToken
            if (slToken == null) {
                send(
                    PairingState(
                        mode = request.mode,
                        phase = nextPhase(phase, PairingEvent.FAILED),
                        errorMessage = "Connectez votre compte Smart Life (QR) ou saisissez un jeton manuel."
                    )
                )
                return@channelFlow
            }
            try {
                resolvedHomeId = request.homeId
                    ?: SmartLifeImporter.fetchHomes(slToken).firstOrNull()?.homeId
                    ?: throw IllegalStateException("Aucun foyer Smart Life trouvé sur ce compte.")
                val pairingToken = SmartLifeImporter.createPairingToken(slToken, resolvedHomeId)
                compositeToken = pairingToken.compositeToken
                rawTokenForPolling = pairingToken.token
            } catch (ce: CancellationException) {
                throw ce
            } catch (e: Exception) {
                DiagnosticLog.recordThrowable("WARN", TAG, e)
                send(
                    PairingState(
                        mode = request.mode,
                        phase = nextPhase(phase, PairingEvent.FAILED),
                        errorMessage = e.message ?: "Impossible de préparer le jeton d'appairage."
                    )
                )
                return@channelFlow
            }
        }

        // Concurrent LAN discovery watcher for new devices
        val discoveredRef = AtomicReference<DiscoveredTuyaDevice?>(null)
        val discoveryJob = launch(Dispatchers.IO) {
            TuyaLanDiscovery.discover(acquireMulticastLock).collect { found ->
                if (found.gwId.isNotBlank() && found.gwId !in request.existingDeviceIds) {
                    discoveredRef.compareAndSet(null, found)
                }
            }
        }

        try {
            // Step 2: Transmit Wi-Fi credentials (AP or EZ)
            phase = nextPhase(phase, PairingEvent.TOKEN_READY_SEND)
            var packetsSent = 0
            var apAckReceived = false
            val detectedGw = if (request.mode == PairingMode.AP) detectDeviceApGateway() else null

            send(
                PairingState(
                    mode = request.mode,
                    phase = phase,
                    statusMessage = if (request.mode == PairingMode.AP) {
                        "Envoi de la configuration Wi-Fi vers l'appareil (UDP 6669)…"
                    } else {
                        "Diffusion SmartConfig EZ en cours (UDP 30011)…"
                    },
                    detectedGatewayIp = detectedGw,
                    packetsSent = 0
                )
            )

            if (request.mode == PairingMode.AP) {
                val apResult = runApTransmit(
                    ssid = ssid,
                    password = request.password,
                    token = compositeToken,
                    durationMs = request.apSendDurationMs,
                    discoveredRef = discoveredRef,
                    onProgress = { sent, ack, gw ->
                        packetsSent = sent
                        apAckReceived = ack
                        trySend(
                            PairingState(
                                mode = PairingMode.AP,
                                phase = PairingPhase.SENDING_WIFI,
                                statusMessage = if (ack) {
                                    "Configuration reçue par l'appareil ! Reconnectez-vous à votre Wi-Fi…"
                                } else {
                                    "Envoi de la configuration Wi-Fi ($sent paquets)…"
                                },
                                detectedGatewayIp = gw,
                                packetsSent = sent,
                                apAckReceived = ack
                            )
                        )
                    }
                )
                packetsSent = apResult.packetsSent
                apAckReceived = apResult.ackReceived
            } else {
                val multicastLock = runCatching { acquireMulticastLock() }.getOrNull()
                val ezResult = try {
                    runEzTransmitAndPoll(
                        request = request,
                        ssid = ssid,
                        token = compositeToken,
                        rawTokenForPolling = rawTokenForPolling,
                        homeId = resolvedHomeId,
                        discoveredRef = discoveredRef,
                        onProgress = { sent ->
                            packetsSent = sent
                            trySend(
                                PairingState(
                                    mode = PairingMode.EZ,
                                    phase = PairingPhase.SENDING_WIFI,
                                    statusMessage = "Diffusion SmartConfig EZ ($sent trames envoyées)…",
                                    packetsSent = sent
                                )
                            )
                        }
                    )
                } finally {
                    runCatching { multicastLock?.close() }
                }
                if (ezResult != null) {
                    send(
                        PairingState(
                            mode = PairingMode.EZ,
                            phase = nextPhase(phase, PairingEvent.DEVICE_FOUND),
                            statusMessage = "Appareil appairé avec succès !",
                            packetsSent = packetsSent,
                            result = ezResult
                        )
                    )
                    return@channelFlow
                }
            }

            // Step 3: Wait for cloud activation + LAN broadcast
            phase = nextPhase(phase, PairingEvent.WIFI_SENT_OR_ACKED)
            send(
                PairingState(
                    mode = request.mode,
                    phase = phase,
                    statusMessage = if (request.mode == PairingMode.AP) {
                        "En attente d'activation… Reconnectez votre appareil à votre Wi-Fi habituel si nécessaire."
                    } else {
                        "En attente de connexion et d'activation de l'appareil sur le réseau…"
                    },
                    detectedGatewayIp = detectedGw,
                    packetsSent = packetsSent,
                    apAckReceived = apAckReceived
                )
            )

            val deadlineMs = System.currentTimeMillis() + request.activationTimeoutMs
            while (isActive && System.currentTimeMillis() < deadlineMs) {
                val foundLan = discoveredRef.get()
                val slToken = request.smartLifeToken

                if (slToken != null) {
                    val activated = safePollActivatedDevices(
                        tokenInfo = slToken,
                        token = rawTokenForPolling,
                        existingDeviceIds = request.existingDeviceIds,
                        homeId = resolvedHomeId
                    )

                    val matchedSl = activated.firstOrNull()
                    if (matchedSl != null) {
                        val lanMatch = discoveredRef.get()?.takeIf { it.gwId == matchedSl.id }
                            ?: foundLan?.takeIf { it.gwId == matchedSl.id }
                        send(
                            PairingState(
                                mode = request.mode,
                                phase = nextPhase(phase, PairingEvent.DEVICE_FOUND),
                                statusMessage = "Appareil détecté et activé !",
                                detectedGatewayIp = detectedGw,
                                packetsSent = packetsSent,
                                apAckReceived = apAckReceived,
                                result = PairedDeviceResult(
                                    smartLifeDevice = matchedSl,
                                    discoveredDevice = lanMatch
                                )
                            )
                        )
                        return@channelFlow
                    }
                } else if (foundLan != null) {
                    send(
                        PairingState(
                            mode = request.mode,
                            phase = nextPhase(phase, PairingEvent.DEVICE_FOUND),
                            statusMessage = "Nouvel appareil détecté sur le réseau local !",
                            detectedGatewayIp = detectedGw,
                            packetsSent = packetsSent,
                            apAckReceived = apAckReceived,
                            result = PairedDeviceResult(discoveredDevice = foundLan)
                        )
                    )
                    return@channelFlow
                }

                delay(POLL_INTERVAL_MS)
            }

            // Last-chance check if LAN device appeared even when Smart Life poll didn't return yet
            val fallbackLan = discoveredRef.get()
            if (fallbackLan != null) {
                send(
                    PairingState(
                        mode = request.mode,
                        phase = nextPhase(phase, PairingEvent.DEVICE_FOUND),
                        statusMessage = "Appareil détecté sur le réseau local !",
                        detectedGatewayIp = detectedGw,
                        packetsSent = packetsSent,
                        apAckReceived = apAckReceived,
                        result = PairedDeviceResult(discoveredDevice = fallbackLan)
                    )
                )
                return@channelFlow
            }

            send(
                PairingState(
                    mode = request.mode,
                    phase = nextPhase(phase, PairingEvent.FAILED),
                    errorMessage = "Délai dépassé sans réponse de l'appareil. Vérifiez le mot de passe Wi-Fi 2,4 GHz et réessayez.",
                    detectedGatewayIp = detectedGw,
                    packetsSent = packetsSent,
                    apAckReceived = apAckReceived
                )
            )
        } catch (ce: CancellationException) {
            throw ce
        } catch (e: Exception) {
            DiagnosticLog.recordThrowable("WARN", TAG, e)
            send(
                PairingState(
                    mode = request.mode,
                    phase = nextPhase(phase, PairingEvent.FAILED),
                    errorMessage = e.message ?: "Erreur réseau lors de l'appairage Wi-Fi."
                )
            )
        } finally {
            discoveryJob.cancel()
        }
    }

    private suspend fun safePollActivatedDevices(
        tokenInfo: SmartLifeTokenInfo,
        token: String,
        existingDeviceIds: Set<String>,
        homeId: Long
    ): List<SmartLifeImportedDevice> = try {
        SmartLifeImporter.pollActivatedDevices(
            tokenInfo = tokenInfo,
            token = token,
            existingDeviceIds = existingDeviceIds,
            homeId = homeId
        )
    } catch (ce: CancellationException) {
        throw ce
    } catch (_: Exception) {
        emptyList()
    }

    private data class ApTransmitSummary(val packetsSent: Int, val ackReceived: Boolean)

    private suspend fun runApTransmit(
        ssid: String,
        password: String,
        token: String,
        durationMs: Long,
        discoveredRef: AtomicReference<DiscoveredTuyaDevice?>,
        onProgress: (packetsSent: Int, ackReceived: Boolean, gatewayIp: String?) -> Unit
    ): ApTransmitSummary = withContext(Dispatchers.IO) {
        var sentCount = 0
        var ackReceived = false
        var seqNo = 1
        val endTime = System.currentTimeMillis() + durationMs

        val socket = runCatching {
            DatagramSocket(null).apply {
                reuseAddress = true
                broadcast = true
                soTimeout = AP_ACK_SOCKET_TIMEOUT_MS
                bind(InetSocketAddress(AP_UDP_PORT))
            }
        }.getOrElse {
            DatagramSocket().apply {
                broadcast = true
                soTimeout = AP_ACK_SOCKET_TIMEOUT_MS
            }
        }

        try {
            val rxBuf = ByteArray(1024)
            val rxPacket = DatagramPacket(rxBuf, rxBuf.size)
            while (currentCoroutineContext().isActive &&
                System.currentTimeMillis() < endTime &&
                discoveredRef.get() == null
            ) {
                val detectedGw = detectDeviceApGateway()
                val targets = buildList {
                    if (detectedGw != null) add(detectedGw)
                    for (t in DEFAULT_AP_TARGETS) {
                        if (t !in this) add(t)
                    }
                }
                val frame = buildApConfigPacket(ssid, password, token, seqNo++)
                for (ip in targets) {
                    runCatching {
                        val addr = InetAddress.getByName(ip)
                        socket.send(DatagramPacket(frame, frame.size, addr, AP_UDP_PORT))
                    }
                }
                sentCount++

                // Listen briefly for UDP 6669 ACK from the device
                val listenDeadline = System.currentTimeMillis() + AP_SEND_INTERVAL_MS
                while (currentCoroutineContext().isActive && System.currentTimeMillis() < listenDeadline) {
                    rxPacket.length = rxBuf.size
                    try {
                        socket.receive(rxPacket)
                        if (isApAckPacket(rxPacket.data, rxPacket.length)) {
                            ackReceived = true
                            break
                        }
                    } catch (_: SocketTimeoutException) {
                        // Continue loop
                    } catch (_: Exception) {
                        break
                    }
                }

                onProgress(sentCount, ackReceived, detectedGw)
                if (ackReceived) {
                    // Send one confirmation burst then proceed to activation wait
                    delay(AP_SEND_INTERVAL_MS)
                    break
                }
            }
            ApTransmitSummary(sentCount, ackReceived)
        } finally {
            runCatching { socket.close() }
        }
    }

    private suspend fun runEzTransmitAndPoll(
        request: ProvisioningRequest,
        ssid: String,
        token: String,
        rawTokenForPolling: String,
        homeId: Long,
        discoveredRef: AtomicReference<DiscoveredTuyaDevice?>,
        onProgress: (framesSent: Int) -> Unit
    ): PairedDeviceResult? = withContext(Dispatchers.IO) {
        val lengths = buildEzPacketLengths(ssid, request.password, token)
        val broadcastAddr = InetAddress.getByName(EZ_BROADCAST_ADDRESS)
        val maxLen = lengths.maxOrNull() ?: 512
        val dummyPayload = ByteArray(maxLen) { 0x55 }
        val deadlineMs = System.currentTimeMillis() + request.ezTimeoutMs
        var framesSent = 0
        var lastPollMs = 0L

        val socket = DatagramSocket().apply { broadcast = true }
        try {
            while (currentCoroutineContext().isActive && System.currentTimeMillis() < deadlineMs) {
                for (len in lengths) {
                    if (!currentCoroutineContext().isActive) break
                    runCatching {
                        socket.send(DatagramPacket(dummyPayload, len, broadcastAddr, EZ_UDP_PORT))
                    }
                    delay(EZ_INTER_PACKET_DELAY_MS)
                }
                framesSent++
                onProgress(framesSent)

                val foundLan = discoveredRef.get()
                if (foundLan != null && request.smartLifeToken == null) {
                    return@withContext PairedDeviceResult(discoveredDevice = foundLan)
                }

                val now = System.currentTimeMillis()
                val slToken = request.smartLifeToken
                if (slToken != null && now - lastPollMs >= POLL_INTERVAL_MS) {
                    lastPollMs = now
                    val activated = safePollActivatedDevices(
                        tokenInfo = slToken,
                        token = rawTokenForPolling,
                        existingDeviceIds = request.existingDeviceIds,
                        homeId = homeId
                    )
                    val first = activated.firstOrNull()
                    if (first != null) {
                        val lanMatch = discoveredRef.get()?.takeIf { it.gwId == first.id }
                        return@withContext PairedDeviceResult(smartLifeDevice = first, discoveredDevice = lanMatch)
                    }
                }

                delay(EZ_CYCLE_PAUSE_MS)
            }
            null
        } finally {
            runCatching { socket.close() }
        }
    }

    private fun collectActiveIpv4Addresses(): List<String> = runCatching {
        val result = mutableListOf<String>()
        val interfaces = NetworkInterface.getNetworkInterfaces() ?: return emptyList()
        while (interfaces.hasMoreElements()) {
            val iface = interfaces.nextElement()
            if (!iface.isUp || iface.isLoopback) continue
            val addrs = iface.inetAddresses
            while (addrs.hasMoreElements()) {
                val addr = addrs.nextElement()
                if (addr is Inet4Address && !addr.isLoopbackAddress) {
                    addr.hostAddress?.let { result += it }
                }
            }
        }
        result
    }.getOrDefault(emptyList())

    private fun runShortCommand(command: List<String>): String? = runCatching {
        val proc = ProcessBuilder(command)
            .redirectErrorStream(true)
            .start()
        val finished = proc.waitFor(CMD_TIMEOUT_MS, TimeUnit.MILLISECONDS)
        if (!finished) {
            proc.destroyForcibly()
            return null
        }
        if (proc.exitValue() != 0) return null
        proc.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
    }.getOrNull()

    private fun writeIntBE(buf: ByteArray, offset: Int, value: Int) {
        buf[offset] = ((value ushr 24) and 0xFF).toByte()
        buf[offset + 1] = ((value ushr 16) and 0xFF).toByte()
        buf[offset + 2] = ((value ushr 8) and 0xFF).toByte()
        buf[offset + 3] = (value and 0xFF).toByte()
    }

    private fun readIntBE(buf: ByteArray, offset: Int): Int =
        ((buf[offset].toInt() and 0xFF) shl 24) or
            ((buf[offset + 1].toInt() and 0xFF) shl 16) or
            ((buf[offset + 2].toInt() and 0xFF) shl 8) or
            (buf[offset + 3].toInt() and 0xFF)
}
