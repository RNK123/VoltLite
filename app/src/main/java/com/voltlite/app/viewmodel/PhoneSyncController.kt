package com.voltlite.app.viewmodel

import com.voltlite.app.protocol.PhoneSyncServer
import com.voltlite.app.protocol.PhoneSyncSession
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/**
 * Race-free lifecycle controller for [PhoneSyncServer], ensuring port 47832 is bound
 * exclusively while the Sync dialog is open and closed cleanly off the main thread.
 */
internal class PhoneSyncController(private val scope: CoroutineScope) {

    private val lock = Any()
    private var server: PhoneSyncServer? = null
    private var startJob: Job? = null
    private var generation: Long = 0L

    private val _session = MutableStateFlow<PhoneSyncSession?>(null)
    val session: StateFlow<PhoneSyncSession?> = _session.asStateFlow()

    val isActive: Boolean
        get() = _session.value != null

    fun start(
        infoProvider: () -> Pair<Int, List<String>>,
        jsonProvider: () -> String
    ) {
        val gen: Long
        val previous: PhoneSyncServer?
        synchronized(lock) {
            gen = ++generation
            startJob?.cancel()
            previous = server
            server = null
        }
        val job = scope.launch(Dispatchers.IO) {
            previous?.stop()
            if (!isCurrent(gen)) return@launch

            val next = PhoneSyncServer(
                infoProvider = infoProvider,
                jsonProvider = jsonProvider,
                onSynced = { _session.update { it?.copy(synced = true) } }
            )
            val started = next.start()
            val keep = synchronized(lock) {
                if (generation == gen) {
                    server = next
                    true
                } else {
                    false
                }
            }
            if (keep) {
                _session.value = started
            } else {
                next.stop()
            }
        }
        synchronized(lock) {
            if (generation == gen) {
                startJob = job
            }
        }
    }

    fun stop() {
        val toStop = takeForShutdown()
        _session.value = null
        if (toStop != null) {
            scope.launch(Dispatchers.IO) { toStop.stop() }
        }
    }

    fun takeForShutdown(): PhoneSyncServer? = synchronized(lock) {
        generation++
        startJob?.cancel()
        startJob = null
        server.also { server = null }
    }

    private fun isCurrent(gen: Long): Boolean = synchronized(lock) { generation == gen }
}
