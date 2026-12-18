package com.voltlite.app.protocol

import com.voltlite.app.model.ConnectionState
import com.voltlite.app.model.DeviceConfig
import com.voltlite.app.model.DeviceRuntimeState
import com.voltlite.app.model.TuyaProtocolVersion
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.JsonPrimitive
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.net.SocketTimeoutException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import kotlin.random.Random

/**
 * Short-lived burst TCP client for Tuya local LAN protocol (v3.1 / v3.3 / v3.4).
 * Uses bounded on-demand warm windows + jittered contention retry (never a continuous keep-alive
 * loop on Android) so multiple clients safely share the device's single port-6668 slot.
 */
class TuyaLocalClient(
    private val config: DeviceConfig,
    private val scope: CoroutineScope,
    private val onWrongIpOrKey: (() -> Unit)? = null,
    private val isForegroundProvider: () -> Boolean = { true },
    private val port: Int = DEFAULT_PORT,
    private val connectTimeoutMs: Int = DEFAULT_CONNECT_TIMEOUT_MS,
    private val readTimeoutMs: Int = DEFAULT_READ_TIMEOUT_MS,
    private val postCommandWarmMs: Long = DEFAULT_POST_COMMAND_WARM_MS,
    private val defaultPreWarmMs: Long = DeviceController.DEFAULT_PREWARM_MS,
    private val warmReadTimeoutMs: Long = DEFAULT_WARM_READ_TIMEOUT_MS,
    private val foregroundPollIntervalMs: Long = DEFAULT_FOREGROUND_POLL_MS
) : DeviceController {

    private class ActiveSession(
        val socket: Socket,
        val input: InputStream,
        val output: OutputStream,
        val keys: TuyaKeyMaterial
    ) {
        @Volatile var unackedDps: Map<Int, JsonPrimitive>? = null
        @Volatile var lastControlSentMonoMs: Long = 0L
        @Volatile var lastControlSeq: Int = 0
    }

    private class WrongDeviceException(message: String) : IllegalStateException(message)

    private val baseKeys = TuyaKeyMaterial.fromLocalKey(config.localKey)
    private val isV34 = config.protocolVersion == TuyaProtocolVersion.V3_4
    private val v31QueryPayload: ByteArray? = if (config.protocolVersion == TuyaProtocolVersion.V3_1) {
        TuyaJsonCodec.buildV31QueryJson(config.deviceId).toByteArray(Charsets.UTF_8)
    } else {
        null
    }
    private val numericTargetAddress = TuyaTransport.parseIpv4SocketAddress(config.ip, port)

    private val _state = MutableStateFlow(DeviceStateReducer.initialState(config))
    override val state: StateFlow<DeviceRuntimeState> = _state.asStateFlow()

    private val seqGen = AtomicInteger(1)
    private val consecutiveFailures = AtomicInteger(0)
    private val refreshRequested = AtomicBoolean(true)
    private val hasVerifiedDeviceOnce = AtomicBoolean(false)
    private val inWarmIdle = AtomicBoolean(false)
    private val isPurePreWarm = AtomicBoolean(false)
    private val warmReleaseAborted = AtomicBoolean(false)
    private val activeWrites = AtomicInteger(0)
    private val warmUntilMonoMs = AtomicLong(0L)
    private val lastRadioActivityMonoMs = AtomicLong(-COLD_WAKE_THRESHOLD_MS)
    private val lastWakeBurstMonoMs = AtomicLong(-WAKE_BURST_COOLDOWN_MS)

    private val jobLock = Any()
    private val pendingLock = Any()
    private val pendingDps = LinkedHashMap<Int, JsonPrimitive>()
    private val pendingSeqTimestamps = ConcurrentHashMap<Int, Long>()
    private val wakeupChannel = Channel<Unit>(Channel.CONFLATED)
    private val writeMutex = Mutex()
    // Reused exclusively on the single runConnectionLoop coroutine (avoids 4 KB alloc every 8s burst).
    private val sharedReadBuf = ByteArray(READ_BUFFER_SIZE)

    private var connectionJob: Job? = null
    private var wakeBurstJob: Job? = null
    @Volatile private var activeSocketRaw: Socket? = null
    @Volatile private var activeSession: ActiveSession? = null

    override fun onForegroundResumed() {
        refreshRequested.set(true)
        if (isForegroundProvider()) {
            extendWarmDeadline(defaultPreWarmMs)
            maybeTriggerColdWakeBurst()
        }
        wakeupChannel.trySend(Unit)
    }

    override fun preWarm(durationMs: Long) {
        val clamped = durationMs.coerceIn(0L, DeviceController.MAX_PREWARM_MS)
        if (clamped == 0L || !isForegroundProvider()) return
        extendWarmDeadline(clamped)
        if (activeSession?.socket?.isClosed == false) return
        maybeTriggerColdWakeBurst()
        wakeupChannel.trySend(Unit)
        ensureConnectionLoop()
    }

    override fun releaseWarmSocket() {
        warmUntilMonoMs.set(0L)
        synchronized(jobLock) {
            wakeBurstJob?.cancel()
            wakeBurstJob = null
        }
        val canAbortNow = (inWarmIdle.get() || isPurePreWarm.get()) &&
            !hasPendingDps() &&
            activeWrites.get() == 0
        if (!canAbortNow) return
        val sock = activeSocketRaw ?: return
        val canResetCleanly = activeSession?.unackedDps == null
        warmReleaseAborted.set(true)
        scope.launch(Dispatchers.IO) {
            if (canResetCleanly && activeWrites.get() == 0) {
                // Free both ends immediately on idle warm release (no FIN-WAIT-2 linger).
                runCatching { sock.setSoLinger(true, 0) }
            }
            runCatching { sock.close() }
        }
    }

    override suspend fun connect() {
        ensureConnectionLoop()
    }

    override suspend fun disconnect() {
        val (jobToCancel, wakeToCancel) = synchronized(jobLock) {
            val pair = connectionJob to wakeBurstJob
            connectionJob = null
            wakeBurstJob = null
            pair
        }
        warmUntilMonoMs.set(0L)
        wakeToCancel?.cancel()
        jobToCancel?.cancel()
        clearPendingDps()
        pendingSeqTimestamps.clear()
        withContext(Dispatchers.IO) { closeSocket() }
    }

    override suspend fun setDps(dps: Map<Int, JsonPrimitive>) {
        if (dps.isEmpty()) return
        applyDpsToState(dps, rttMs = null)

        val firstSession = activeSession
        if (firstSession != null && !firstSession.socket.isClosed && trySendDirect(firstSession, dps)) {
            return
        }

        synchronized(pendingLock) { pendingDps.putAll(dps) }

        // Close the narrow race where activeSession was published while we queued.
        val racedSession = activeSession
        if (racedSession != null && racedSession !== firstSession && !racedSession.socket.isClosed) {
            val drained = drainPendingDps()
            if (drained != null) {
                if (trySendDirect(racedSession, drained)) return
                requeueUnsentDps(drained)
            }
        }

        wakeupChannel.trySend(Unit)
        ensureConnectionLoop()
    }

    override suspend fun refresh() {
        refreshRequested.set(true)
        wakeupChannel.trySend(Unit)
        ensureConnectionLoop()
    }

    private fun maybeTriggerColdWakeBurst() {
        if (!isForegroundProvider() || activeSession?.socket?.isClosed == false) return
        val now = monotonicMs()
        if (now - lastRadioActivityMonoMs.get() < COLD_WAKE_THRESHOLD_MS) return
        val prevWake = lastWakeBurstMonoMs.get()
        if (now - prevWake < WAKE_BURST_COOLDOWN_MS) return
        if (!lastWakeBurstMonoMs.compareAndSet(prevWake, now)) return

        val target = numericTargetAddress ?: return
        if (target.address.isLoopbackAddress) return

        synchronized(jobLock) {
            wakeBurstJob?.cancel()
            wakeBurstJob = scope.launch(Dispatchers.IO) {
                TuyaTransport.sendOneShotUdpWakeBurst(target) {
                    isForegroundProvider() &&
                        warmUntilMonoMs.get() > monotonicMs() &&
                        activeSession == null
                }
            }
        }
    }

    private fun ensureConnectionLoop() {
        synchronized(jobLock) {
            if (connectionJob?.isActive == true) return
            consecutiveFailures.set(0)
            connectionJob = scope.launch(Dispatchers.IO) { runConnectionLoop() }
        }
    }

    private suspend fun CoroutineScope.runConnectionLoop() {
        while (isActive) {
            val hasWork = isForegroundProvider() || hasPendingDps() || refreshRequested.get()
            val succeeded = if (hasWork) executeBurstWithRetries() else false
            if (succeeded && (hasPendingDps() || refreshRequested.get())) continue
            awaitNextWakeup()
        }
    }

    private suspend fun CoroutineScope.executeBurstWithRetries(): Boolean {
        var lastErr: String? = null
        for (attempt in 0 until MAX_BURST_ATTEMPTS) {
            if (!isActive) return false
            warmReleaseAborted.set(false)
            try {
                executeBurst()
                consecutiveFailures.set(0)
                return true
            } catch (e: CancellationException) {
                throw e
            } catch (e: WrongDeviceException) {
                lastErr = e.message ?: ERR_UNEXPECTED_DEVICE
                break
            } catch (e: Exception) {
                if (warmReleaseAborted.getAndSet(false) && !hasPendingDps() && !refreshRequested.get()) {
                    return true
                }
                lastErr = e.message ?: ERR_CONNECT_FAILED
                if (attempt + 1 < MAX_BURST_ATTEMPTS) {
                    delay(retryJitterMs(attempt))
                }
            }
        }
        if (isActive) recordBurstFailure(lastErr)
        return false
    }

    private fun retryJitterMs(attempt: Int): Long = if (attempt == 0) {
        Random.nextLong(FIRST_RETRY_MIN_MS, FIRST_RETRY_MAX_MS)
    } else {
        Random.nextLong(SECOND_RETRY_MIN_MS, SECOND_RETRY_MAX_MS)
    }

    private fun recordBurstFailure(lastErr: String?) {
        // Drop stale queued commands once all attempts fail so a shutter never moves unexpectedly later.
        clearPendingDps()
        val failures = consecutiveFailures.incrementAndGet()
        if (failures >= OFFLINE_FAILURE_THRESHOLD) {
            if (failures == OFFLINE_FAILURE_THRESHOLD) onWrongIpOrKey?.invoke()
            _state.update {
                it.copy(
                    connectionState = ConnectionState.OFFLINE,
                    errorMessage = lastErr ?: ERR_OFFLINE
                )
            }
        }
    }

    private suspend fun awaitNextWakeup() {
        if (isForegroundProvider()) {
            withTimeoutOrNull(foregroundPollIntervalMs) { wakeupChannel.receive() }
        } else {
            // Zero periodic wakeups while backgrounded; wait for explicit resume or command.
            wakeupChannel.receive()
        }
    }

    private suspend fun CoroutineScope.executeBurst() {
        val purePreWarm = !hasPendingDps() &&
            !refreshRequested.get() &&
            hasVerifiedDeviceOnce.get() &&
            warmUntilMonoMs.get() > monotonicMs()
        isPurePreWarm.set(purePreWarm)

        try {
            val session = openConnectedSession()
            val initialReadLen = runInitialBurstPhase(session, sharedReadBuf, purePreWarm)
            runWarmWindowLoop(session, sharedReadBuf, initialReadLen)
        } finally {
            isPurePreWarm.set(false)
            inWarmIdle.set(false)
            closeSocket()
        }
    }

    private fun openConnectedSession(): ActiveSession {
        val sock = Socket()
        activeSocketRaw = sock
        TuyaTransport.configureLowLatencySocket(sock, readTimeoutMs)
        sock.connect(numericTargetAddress ?: InetSocketAddress(config.ip, port), connectTimeoutMs)
        lastRadioActivityMonoMs.set(monotonicMs())
        val input = sock.getInputStream()
        val output = sock.getOutputStream()
        val sessionKeys = if (isV34) {
            TuyaTransport.negotiateV34SessionKey(input, output, baseKeys) { seqGen.getAndIncrement() }
        } else {
            baseKeys
        }
        return ActiveSession(sock, input, output, sessionKeys)
    }

    private suspend fun runInitialBurstPhase(
        session: ActiveSession,
        readBuf: ByteArray,
        purePreWarm: Boolean
    ): Int {
        val initialDps = synchronized(pendingLock) {
            val drained = drainPendingDpsLocked()
            if (drained != null || purePreWarm) activeSession = session
            drained
        }

        if (initialDps != null) {
            isPurePreWarm.set(false)
            sendControlWithRequeue(session, initialDps)
            markConnected()
            extendWarmIfForeground(postCommandWarmMs)
            return 0
        }
        if (purePreWarm) {
            markConnected()
            return 0
        }

        isPurePreWarm.set(false)
        refreshRequested.set(false)
        withTrackedWrite { sendQuery(session) }
        val readLen = readUntilValidResponse(session, readBuf)
        if (readLen < 0) error(ERR_INVALID_RESPONSE)
        hasVerifiedDeviceOnce.set(true)
        synchronized(pendingLock) { activeSession = session }
        markConnected()
        return readLen
    }

    private suspend fun CoroutineScope.runWarmWindowLoop(
        session: ActiveSession,
        readBuf: ByteArray,
        initialReadLen: Int
    ) {
        var readLen = initialReadLen
        while (isActive && !session.socket.isClosed) {
            val queued = drainPendingDps()
            if (queued != null) {
                isPurePreWarm.set(false)
                sendControlWithRequeue(session, queued)
                extendWarmIfForeground(postCommandWarmMs)
                continue
            }
            if (!isForegroundProvider()) break
            val remainingMs = warmUntilMonoMs.get() - monotonicMs()
            if (remainingMs <= 0L) break

            val nextLen = readWarmChunk(session, readBuf, readLen, remainingMs)
            if (nextLen < 0) {
                rethrowIfUnackedReset(session)
                break
            }
            readLen = nextLen
        }
    }

    private fun readWarmChunk(
        session: ActiveSession,
        readBuf: ByteArray,
        readLen: Int,
        remainingMs: Long
    ): Int {
        // Commands already bypass readWarmChunk via trySendDirect(), so use a longer read timeout
        // when no unacked command is pending (cuts ~80% of SocketTimeoutException allocations).
        val maxSliceMs = if (session.unackedDps != null) {
            minOf(warmReadTimeoutMs, UNACKED_POLL_TIMEOUT_MS)
        } else {
            warmReadTimeoutMs
        }
        session.socket.soTimeout = remainingMs.coerceIn(1L, maxSliceMs).toInt()
        inWarmIdle.set(true)
        return try {
            readAndDrain(session, readBuf, readLen)
        } catch (_: SocketTimeoutException) {
            if (session.unackedDps != null &&
                monotonicMs() - session.lastControlSentMonoMs >= UNACKED_RETRY_WINDOW_MS
            ) {
                session.unackedDps = null
            }
            readLen
        } catch (e: WrongDeviceException) {
            throw e
        } catch (_: Exception) {
            -1
        } finally {
            inWarmIdle.set(false)
        }
    }

    private fun CoroutineScope.rethrowIfUnackedReset(session: ActiveSession) {
        val unacked = session.unackedDps ?: return
        if (isActive &&
            !warmReleaseAborted.get() &&
            monotonicMs() - session.lastControlSentMonoMs < UNACKED_RETRY_WINDOW_MS
        ) {
            session.unackedDps = null
            requeueUnsentDps(unacked)
            throw IOException(ERR_RESET_BEFORE_ACK)
        }
    }

    private suspend inline fun <T> withTrackedWrite(crossinline block: () -> T): T =
        writeMutex.withLock {
            activeWrites.incrementAndGet()
            try {
                block()
            } finally {
                activeWrites.decrementAndGet()
            }
        }

    private suspend fun trySendDirect(session: ActiveSession, dps: Map<Int, JsonPrimitive>): Boolean =
        withContext(Dispatchers.IO) {
            runCatching {
                writeMutex.withLock {
                    if (activeSession !== session || session.socket.isClosed) return@withLock false
                    activeWrites.incrementAndGet()
                    try {
                        sendControl(session, dps)
                    } finally {
                        activeWrites.decrementAndGet()
                    }
                    extendWarmIfForeground(postCommandWarmMs)
                    true
                }
            }.getOrDefault(false)
        }

    private suspend fun sendControlWithRequeue(session: ActiveSession, dps: Map<Int, JsonPrimitive>) {
        try {
            withTrackedWrite { sendControl(session, dps) }
        } catch (e: Exception) {
            requeueUnsentDps(dps)
            throw e
        }
    }

    private fun sendQuery(session: ActiveSession) {
        val nowSec = System.currentTimeMillis() / MILLIS_PER_SECOND
        when (config.protocolVersion) {
            TuyaProtocolVersion.V3_1 -> sendFrame(session, TuyaPacket.CMD_DP_QUERY, v31QueryPayload!!)
            TuyaProtocolVersion.V3_3 -> sendFrame(
                session,
                TuyaPacket.CMD_DP_QUERY,
                TuyaJsonCodec.buildQueryJson(config.deviceId, nowSec).toByteArray(Charsets.UTF_8)
            )
            TuyaProtocolVersion.V3_4 -> sendFrame(
                session,
                TuyaPacket.CMD_DP_QUERY_NEW,
                TuyaJsonCodec.buildQueryJson(config.deviceId, nowSec).toByteArray(Charsets.UTF_8)
            )
        }
    }

    private fun sendControl(session: ActiveSession, dps: Map<Int, JsonPrimitive>) {
        val jsonStr = TuyaJsonCodec.buildControlJsonIntKeys(
            deviceId = config.deviceId,
            dps = dps,
            timestampSec = System.currentTimeMillis() / MILLIS_PER_SECOND,
            isV34 = isV34
        )
        val cmd = if (isV34) TuyaPacket.CMD_CONTROL_NEW else TuyaPacket.CMD_CONTROL
        val seq = seqGen.getAndIncrement()
        // Record before flushing bytes so an ultra-fast ACK cannot race ahead of unackedDps.
        val prev = session.unackedDps
        session.lastControlSeq = seq
        session.lastControlSentMonoMs = monotonicMs()
        session.unackedDps = if (prev == null) dps else prev + dps
        try {
            sendFrameWithSeq(session, seq, cmd, jsonStr.toByteArray(Charsets.UTF_8))
        } catch (e: Exception) {
            session.unackedDps = prev
            throw e
        }
    }

    private fun sendFrame(session: ActiveSession, cmd: Int, payload: ByteArray) {
        sendFrameWithSeq(session, seqGen.getAndIncrement(), cmd, payload)
    }

    private fun sendFrameWithSeq(session: ActiveSession, seq: Int, cmd: Int, payload: ByteArray) {
        val keys = session.keys
        val frame = when (config.protocolVersion) {
            TuyaProtocolVersion.V3_1 -> TuyaPacket.encodeV31(seq, cmd, payload, keys.keyBytes, keys.aesKey)
            TuyaProtocolVersion.V3_3 -> TuyaPacket.encodeV33(seq, cmd, payload, keys.aesKey)
            TuyaProtocolVersion.V3_4 -> TuyaPacket.encodeV34(seq, cmd, payload, keys.aesKey, keys.hmacKey)
        }
        if (pendingSeqTimestamps.size > MAX_PENDING_TIMESTAMPS) pendingSeqTimestamps.clear()
        pendingSeqTimestamps[seq] = System.nanoTime()
        session.output.write(frame)
        session.output.flush()
        lastRadioActivityMonoMs.set(monotonicMs())
    }

    private fun readUntilValidResponse(session: ActiveSession, readBuf: ByteArray): Int {
        var len = 0
        repeat(MAX_QUERY_READ_CHUNKS) {
            var gotJson = false
            len = readAndDrain(session, readBuf, len) { if (it) gotJson = true }
            if (len < 0) return -1
            if (gotJson) return len
        }
        return -1
    }

    private inline fun readAndDrain(
        session: ActiveSession,
        readBuf: ByteArray,
        initialLen: Int,
        onFrame: (hasJson: Boolean) -> Unit = {}
    ): Int {
        var len = if (initialLen >= readBuf.size) {
            TuyaTransport.compactOrTrimGarbage(readBuf, initialLen)
        } else {
            initialLen
        }
        val n = session.input.read(readBuf, len, readBuf.size - len)
        if (n <= 0) return -1
        len += n
        while (len >= TuyaPacket.HEADER_SIZE) {
            val bounds = TuyaPacket.findCompleteFrameBounds(readBuf, len)
            if (bounds < 0L) break
            val start = TuyaPacket.boundsStart(bounds)
            val totalLen = TuyaPacket.boundsLength(bounds)
            val decoded = TuyaPacket.decode(
                frame = readBuf,
                offset = start,
                frameLength = totalLen,
                version = config.protocolVersion,
                aesKeySpec = session.keys.aesKey,
                hmacKeySpec = session.keys.hmacKey
            )
            len = TuyaTransport.consumePrefix(readBuf, len, start + totalLen)
            onFrame(handleDecodedFrame(session, decoded))
        }
        return len
    }

    private fun handleDecodedFrame(session: ActiveSession, decoded: DecodedPacket): Boolean {
        lastRadioActivityMonoMs.set(monotonicMs())
        if (session.unackedDps != null &&
            decoded.returnCode == 0 &&
            (decoded.seqNo == session.lastControlSeq ||
                decoded.cmd == TuyaPacket.CMD_CONTROL ||
                decoded.cmd == TuyaPacket.CMD_CONTROL_NEW ||
                decoded.cmd == TuyaPacket.CMD_STATUS)
        ) {
            session.unackedDps = null
        }

        val rtt = pendingSeqTimestamps.remove(decoded.seqNo)?.let { sentNs ->
            ((System.nanoTime() - sentNs) / NANOS_PER_MILLI).toInt().coerceIn(MIN_RTT_MS, MAX_RTT_MS)
        }
        val jsonText = decoded.jsonText ?: run {
            if (decoded.returnCode == 0 && rtt != null) updateLatencyOnly(rtt)
            return false
        }

        val parsed = TuyaJsonCodec.parseResponse(jsonText)
        if (parsed.devId != null && parsed.devId != config.deviceId) {
            onWrongIpOrKey?.invoke()
            throw WrongDeviceException("IP appartient à un autre appareil (${parsed.devId})")
        }
        hasVerifiedDeviceOnce.set(true)
        if (parsed.dps.isNotEmpty()) {
            applyDpsToState(parsed.dps, rttMs = rtt)
        } else if (rtt != null) {
            updateLatencyOnly(rtt)
        }
        return true
    }

    private fun markConnected() {
        _state.update { current ->
            if (current.connectionState == ConnectionState.CONNECTED && current.errorMessage == null) {
                current
            } else {
                current.copy(connectionState = ConnectionState.CONNECTED, errorMessage = null)
            }
        }
    }

    private fun updateLatencyOnly(rttMs: Int) {
        _state.update { current ->
            if (current.latencyMs == rttMs) current else current.copy(latencyMs = rttMs)
        }
    }

    private fun applyDpsToState(dps: Map<Int, JsonPrimitive>, rttMs: Int?) {
        _state.update { current -> DeviceStateReducer.applyLocalDps(current, config, dps, rttMs) }
    }

    private fun hasPendingDps(): Boolean = synchronized(pendingLock) { pendingDps.isNotEmpty() }

    private fun drainPendingDps(): Map<Int, JsonPrimitive>? =
        synchronized(pendingLock) { drainPendingDpsLocked() }

    private fun drainPendingDpsLocked(): Map<Int, JsonPrimitive>? {
        if (pendingDps.isEmpty()) return null
        return LinkedHashMap(pendingDps).also { pendingDps.clear() }
    }

    private fun requeueUnsentDps(unsent: Map<Int, JsonPrimitive>) {
        synchronized(pendingLock) {
            for ((k, v) in unsent) pendingDps.putIfAbsent(k, v)
        }
    }

    private fun clearPendingDps() {
        synchronized(pendingLock) { pendingDps.clear() }
    }

    private fun extendWarmIfForeground(durationMs: Long) {
        if (isForegroundProvider()) extendWarmDeadline(durationMs)
    }

    private fun extendWarmDeadline(durationMs: Long) {
        val target = monotonicMs() + durationMs.coerceIn(0L, DeviceController.MAX_PREWARM_MS)
        while (true) {
            val prev = warmUntilMonoMs.get()
            if (prev >= target || warmUntilMonoMs.compareAndSet(prev, target)) return
        }
    }

    private fun closeSocket() {
        synchronized(pendingLock) { activeSession = null }
        val sock = activeSocketRaw
        activeSocketRaw = null
        runCatching { sock?.close() }
    }

    companion object {
        const val DEFAULT_PORT = TuyaTransport.TUYA_TCP_PORT
        const val DEFAULT_CONNECT_TIMEOUT_MS = 900
        const val DEFAULT_READ_TIMEOUT_MS = 1_100
        // Matches ESP8266 ~3s DTIM=1 sleep threshold so port 6668 is not held past active window.
        const val DEFAULT_POST_COMMAND_WARM_MS = 3_000L
        const val DEFAULT_WARM_READ_TIMEOUT_MS = 500L
        const val DEFAULT_FOREGROUND_POLL_MS = 8_000L

        private const val UNACKED_POLL_TIMEOUT_MS = 150L

        private const val MAX_BURST_ATTEMPTS = 3
        private const val OFFLINE_FAILURE_THRESHOLD = 3
        private const val FIRST_RETRY_MIN_MS = 20L
        private const val FIRST_RETRY_MAX_MS = 60L
        private const val SECOND_RETRY_MIN_MS = 60L
        private const val SECOND_RETRY_MAX_MS = 120L
        private const val UNACKED_RETRY_WINDOW_MS = 500L
        private const val COLD_WAKE_THRESHOLD_MS = 2_000L
        private const val WAKE_BURST_COOLDOWN_MS = 1_500L
        private const val READ_BUFFER_SIZE = 4_096
        private const val MAX_QUERY_READ_CHUNKS = 4
        private const val MAX_PENDING_TIMESTAMPS = 32
        private const val MIN_RTT_MS = 1
        private const val MAX_RTT_MS = 999
        private const val MILLIS_PER_SECOND = 1_000L
        private const val NANOS_PER_MILLI = 1_000_000L

        private const val ERR_UNEXPECTED_DEVICE = "Appareil inattendu"
        private const val ERR_CONNECT_FAILED = "Connexion impossible"
        private const val ERR_OFFLINE = "Hors ligne"
        private const val ERR_INVALID_RESPONSE = "Réponse invalide de l'appareil"
        private const val ERR_RESET_BEFORE_ACK = "Connexion réinitialisée avant acquittement"

        private val originNano = System.nanoTime()

        private fun monotonicMs(): Long = (System.nanoTime() - originNano) / NANOS_PER_MILLI
    }
}
