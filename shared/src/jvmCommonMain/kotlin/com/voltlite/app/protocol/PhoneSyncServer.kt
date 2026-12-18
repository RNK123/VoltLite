package com.voltlite.app.protocol

import androidx.compose.runtime.Immutable
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import java.io.BufferedReader
import java.io.InputStreamReader
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.ExecutorService
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.SynchronousQueue
import java.util.concurrent.ThreadFactory
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

@Immutable
data class PhoneSyncSession(
    val ip: String,
    val port: Int,
    val synced: Boolean = false
)

/**
 * Lightweight HTTP/UDP server on the phone for 0-typing Wi-Fi sync with VoltLite Desktop.
 * Listens on fixed port 47832 (falling back to ephemeral port 0 if busy) while the
 * Sync dialog is open so the PC can auto-discover the phone without firewall issues.
 */
class PhoneSyncServer(
    private val infoProvider: () -> Pair<Int, List<String>>,
    private val jsonProvider: () -> String,
    private val onSynced: () -> Unit = {},
    private val acquireMulticastLock: () -> AutoCloseable = { AutoCloseable {} }
) {
    companion object {
        const val DEFAULT_PORT = 47832
        private const val DISCOVER_MAGIC = "VOLTLITE_DISCOVER"
        private const val MAX_THREADS = 6
        private const val THREAD_KEEP_ALIVE_SEC = 15L
        private const val CLIENT_TIMEOUT_MS = 3_000
        private const val UDP_BUF_SIZE = 256
        private const val MAX_HEADER_LINES = 64
        private const val HEADER_BUF_CAPACITY = 128
        private const val HTTP_OK = 200
        private const val HTTP_NOT_FOUND = 404
        private const val HTTP_METHOD_NOT_ALLOWED = 405
        private const val METHOD_NOT_ALLOWED_BODY = """{"error":"Method not allowed"}"""
        private const val NOT_FOUND_BODY = """{"error":"Not found"}"""
    }

    private val lifecycleLock = Any()
    private val running = AtomicBoolean(false)
    private var serverSocket: ServerSocket? = null
    private var udpSocket: DatagramSocket? = null
    private var multicastLock: AutoCloseable? = null
    private var executor: ExecutorService? = null

    fun start(): PhoneSyncSession? = startInternal(
        preferredPort = DEFAULT_PORT,
        udpPort = DEFAULT_PORT,
        ipOverride = null
    )

    internal fun startInternal(
        preferredPort: Int,
        udpPort: Int?,
        ipOverride: String?
    ): PhoneSyncSession? = synchronized(lifecycleLock) {
        stopLocked()
        val ip = ipOverride ?: TuyaTransport.findLocalLanIpv4(includeEthAndWifiAlias = true)
            ?: return@synchronized null
        val pool = createDaemonPool()
        executor = pool
        try {
            val socket = bindTcpSocket(preferredPort)
            serverSocket = socket
            running.set(true)
            pool.execute { acceptLoop(socket, pool) }
            if (udpPort != null) startUdpResponder(udpPort, ip, socket.localPort, pool)
            PhoneSyncSession(ip = ip, port = socket.localPort, synced = false)
        } catch (_: Exception) {
            stopLocked()
            null
        }
    }

    fun stop() = synchronized(lifecycleLock) { stopLocked() }

    internal fun currentUdpPort(): Int? = synchronized(lifecycleLock) {
        udpSocket?.takeIf { !it.isClosed }?.localPort
    }

    private fun createDaemonPool(): ThreadPoolExecutor {
        val threadIdx = AtomicInteger(1)
        val factory = ThreadFactory { runnable ->
            Thread(runnable, "voltlite-sync-${threadIdx.getAndIncrement()}").apply { isDaemon = true }
        }
        return ThreadPoolExecutor(
            0,
            MAX_THREADS,
            THREAD_KEEP_ALIVE_SEC,
            TimeUnit.SECONDS,
            SynchronousQueue(),
            factory
        )
    }

    private fun bindTcpSocket(preferredPort: Int): ServerSocket = ServerSocket().apply {
        reuseAddress = true
        try {
            bind(InetSocketAddress(preferredPort))
        } catch (_: Exception) {
            bind(InetSocketAddress(0))
        }
    }

    private fun startUdpResponder(udpPort: Int, ip: String, tcpPort: Int, pool: ExecutorService) {
        runCatching {
            multicastLock = runCatching { acquireMulticastLock() }.getOrNull()
            val udp = DatagramSocket(null).apply {
                reuseAddress = true
                broadcast = true
                bind(InetSocketAddress(udpPort))
            }
            udpSocket = udp
            pool.execute { udpLoop(udp, ip, tcpPort) }
        }.onFailure {
            runCatching { udpSocket?.close() }
            udpSocket = null
            runCatching { multicastLock?.close() }
            multicastLock = null
        }
    }

    private fun stopLocked() {
        running.set(false)
        runCatching { serverSocket?.close() }
        serverSocket = null
        runCatching { udpSocket?.close() }
        udpSocket = null
        runCatching { multicastLock?.close() }
        multicastLock = null
        executor?.shutdownNow()
        executor = null
    }

    private fun udpLoop(udp: DatagramSocket, ip: String, tcpPort: Int) {
        val buf = ByteArray(UDP_BUF_SIZE)
        val packet = DatagramPacket(buf, buf.size)
        while (running.get() && !udp.isClosed) {
            try {
                packet.length = buf.size
                udp.receive(packet)
                val msg = String(packet.data, packet.offset, packet.length, Charsets.UTF_8).trim()
                if (msg == DISCOVER_MAGIC) {
                    val (count, nameList) = infoProvider()
                    val replyBytes = buildInfoJson(count, nameList, ip = ip, port = tcpPort)
                        .toByteArray(Charsets.UTF_8)
                    udp.send(DatagramPacket(replyBytes, replyBytes.size, packet.address, packet.port))
                }
            } catch (_: Exception) {
                if (!running.get()) break
            }
        }
    }

    private fun acceptLoop(socket: ServerSocket, pool: ExecutorService) {
        while (running.get() && !socket.isClosed) {
            try {
                val client = socket.accept()
                try {
                    pool.execute { handleClient(client) }
                } catch (_: RejectedExecutionException) {
                    runCatching { client.close() }
                }
            } catch (_: Exception) {
                if (!running.get()) break
            }
        }
    }

    private fun handleClient(client: Socket) {
        runCatching {
            client.use { sock ->
                sock.tcpNoDelay = true
                sock.soTimeout = CLIENT_TIMEOUT_MS
                val reader = BufferedReader(InputStreamReader(sock.getInputStream(), Charsets.US_ASCII))
                val requestLine = reader.readLine() ?: return
                val firstSpace = requestLine.indexOf(' ')
                if (firstSpace <= 0) return
                val secondSpace = requestLine.indexOf(' ', firstSpace + 1)
                val method = requestLine.substring(0, firstSpace)
                val rawTarget = if (secondSpace > firstSpace) {
                    requestLine.substring(firstSpace + 1, secondSpace)
                } else {
                    requestLine.substring(firstSpace + 1)
                }
                val path = rawTarget.substringBefore('?')

                var headerCount = 0
                while (headerCount < MAX_HEADER_LINES) {
                    val line = reader.readLine() ?: break
                    if (line.isEmpty()) break
                    headerCount++
                }

                if (method != "GET") {
                    writeResponse(sock, HTTP_METHOD_NOT_ALLOWED, METHOD_NOT_ALLOWED_BODY)
                    return
                }
                when (path) {
                    "/info" -> {
                        val (count, nameList) = infoProvider()
                        writeResponse(sock, HTTP_OK, buildInfoJson(count, nameList))
                    }
                    "/export" -> {
                        writeResponse(sock, HTTP_OK, jsonProvider())
                        onSynced()
                    }
                    else -> writeResponse(sock, HTTP_NOT_FOUND, NOT_FOUND_BODY)
                }
            }
        }
    }

    private fun buildInfoJson(
        count: Int,
        nameList: List<String>,
        ip: String? = null,
        port: Int? = null
    ): String = buildJsonObject {
        put("app", "VoltLite")
        if (ip != null) put("ip", ip)
        if (port != null) put("port", port)
        put("deviceCount", count)
        putJsonArray("names") {
            for (name in nameList) add(JsonPrimitive(name))
        }
    }.toString()

    private fun writeResponse(sock: Socket, status: Int, jsonBody: String) {
        val statusText = when (status) {
            HTTP_OK -> "OK"
            HTTP_NOT_FOUND -> "Not Found"
            HTTP_METHOD_NOT_ALLOWED -> "Method Not Allowed"
            else -> "Error"
        }
        val bodyBytes = jsonBody.toByteArray(Charsets.UTF_8)
        val headerBytes = buildString(HEADER_BUF_CAPACITY) {
            append("HTTP/1.1 ").append(status).append(' ').append(statusText).append("\r\n")
            append("Content-Type: application/json; charset=utf-8\r\n")
            append("Content-Length: ").append(bodyBytes.size).append("\r\n")
            append("Connection: close\r\n\r\n")
        }.toByteArray(Charsets.US_ASCII)
        val combined = ByteArray(headerBytes.size + bodyBytes.size)
        System.arraycopy(headerBytes, 0, combined, 0, headerBytes.size)
        System.arraycopy(bodyBytes, 0, combined, headerBytes.size, bodyBytes.size)
        val out = sock.getOutputStream()
        out.write(combined)
        out.flush()
    }
}
