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
