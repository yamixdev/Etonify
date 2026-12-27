package com.etonify.meow_client.singbox

import java.util.UUID
import java.util.concurrent.atomic.AtomicReference

/** Bridges only the probe's asynchronous Intent delivery, not VPN ownership. */
internal class OfflineProbeLaunchLease {
    companion object {
        const val EXTRA = "com.etonify.meow_client.extra.OFFLINE_PROBE_START_LEASE"
        val shared = OfflineProbeLaunchLease()
    }

    private val current = AtomicReference<String?>()

    fun issue(): String = UUID.randomUUID().toString().also(current::set)
    fun isCurrent(token: String): Boolean = current.get() == token
    fun invalidate() { current.set(null) }
    fun invalidateIfCurrent(token: String?) {
        if (token != null) current.updateAndGet { if (it == token) null else it }
    }
}

internal class OfflineProbeStartFailure(
    val code: String,
    message: String?,
    cause: Throwable? = null,
) : IllegalStateException(message, cause)

/**
 * The config-dispatch pipeline runs prepare on its serial I/O lane and launch
 * on the main lane. Both check the same request lease and runtime ownership.
 */
internal class OfflineProbeStart(
    private val isCurrent: () -> Boolean,
    private val runtimeBusy: () -> Boolean,
) {
    fun prepare(
        config: String,
        validate: (String) -> Unit,
        writeConfig: (String) -> Unit,
    ) {
        requireCurrent()
        if (config.isBlank()) {
            throw OfflineProbeStartFailure("empty_config", "Probe config is empty")
        }
        try {
            validate(config)
        } catch (error: Exception) {
            throw OfflineProbeStartFailure("invalid_probe_config", error.message, error)
        }
        requireAvailableForCommit()
        try {
            writeConfig(config)
        } catch (error: OfflineProbeStartFailure) {
            throw error
        } catch (error: Exception) {
            throw OfflineProbeStartFailure("write_config_failed", error.message, error)
        }
    }

    fun launch(dispatch: () -> Unit) {
        // Ownership or the Activity/stop lease can change while the worker
        // finishes. Never launch a stale offline probe.
        requireAvailableForCommit()
        try {
            dispatch()
        } catch (error: Exception) {
            throw OfflineProbeStartFailure("probe_start_failed", error.message, error)
        }
    }

    private fun requireCurrent() {
        if (!isCurrent()) {
            throw OfflineProbeStartFailure("probe_start_cancelled", "Probe request was superseded")
        }
    }

    fun requireAvailableForCommit() {
        requireCurrent()
        if (runtimeBusy()) {
            throw OfflineProbeStartFailure("runtime_busy", "Another native runtime owns the service")
        }
    }
}
