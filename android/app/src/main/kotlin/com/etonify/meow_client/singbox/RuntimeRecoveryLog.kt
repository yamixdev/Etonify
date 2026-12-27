package com.etonify.meow_client.singbox

// Keep in sync with RuntimeEventController._runtimeLogIssueReason.
private val interfaceDialFailure = Regex(
    """\bdial\s+(?:ccmni|wlan|rmnet|swlan|eth|usb|ap)\w*\s*\(\d+\).*?\b(?:network is unreachable|no route to host)\b""",
    RegexOption.IGNORE_CASE,
)

internal fun isRuntimeRecoveryLog(message: String): Boolean =
    message.contains("no available network interface", ignoreCase = true) ||
        message.contains("no usable network interface", ignoreCase = true) ||
        message.contains("error=no_interface", ignoreCase = true) ||
        interfaceDialFailure.containsMatchIn(message)

/**
 * One instance per command-client log stream. The core first sends its saved
 * lines with Reset=true, then libbox calls clearLogs followed by writeLogs,
 * even for an empty iterator. Later resets may carry newly emitted live lines.
 * These callbacks are serial within the core's log stream.
 */
internal class RuntimeLogReplayTracker {
    private var initialBatch = true
    private var initialReset = false

    fun onClearLogs() {
        if (initialBatch) initialReset = true
    }

    fun consumeBatch(): Boolean {
        val historicalReplay = initialBatch && initialReset
        initialBatch = false
        return historicalReplay
    }
}

/** A log event is journal-only after a runtime/command-stream change. */
internal data class RuntimeLogDeliveryContext<T>(
    val sink: RuntimeEventSinkRegistry.Lease<T>,
    val commandEpoch: Long,
    val runtimeGeneration: Long,
) {
    data class Delivery<T>(val sink: T, val staleRuntime: Boolean)

    fun resolve(
        registry: RuntimeEventSinkRegistry<T>,
        activeRuntime: Long,
        acceptsEpoch: (Long) -> Boolean,
    ): Delivery<T>? {
        val current = registry.resolve(sink) ?: return null
        return Delivery(current, runtimeGeneration != activeRuntime || !acceptsEpoch(commandEpoch))
    }
}
