package com.etonify.meow_client.singbox

internal enum class ServerNetwork(val key: String) {
    WIFI("wifi"),
    MOBILE("mobile"),
}

internal data class DefaultNetworkCandidate<T>(
    val value: T,
    val isActive: Boolean,
    val isValidated: Boolean,
    val hasUsableInterface: Boolean,
    val score: Int,
    val isCaptivePortal: Boolean = false,
    val transport: ServerNetwork? = null,
    val isHeadUnit: Boolean = false,
)

/**
 * Prefer a validated physical network. The Android default breaks ties within
 * that tier, but a Wi-Fi link without internet must not hide working cellular.
 */
internal fun <T> selectDefaultNetworkCandidate(
    candidates: List<DefaultNetworkCandidate<T>>,
    current: T?,
    wifiExceptionsEnabled: Boolean = false,
    wifiFailover: Pair<T, T>? = null,
): DefaultNetworkCandidate<T>? {
    val usable = candidates.filter { it.hasUsableInterface }
    val preferred = usable.filterNot { it.isCaptivePortal }.ifEmpty { usable }
    val eligible = if (wifiExceptionsEnabled &&
        preferred.any { it.transport == ServerNetwork.MOBILE && !it.isCaptivePortal }
    ) {
        preferred.filterNot { it.transport == ServerNetwork.WIFI && (it.isHeadUnit || !it.isValidated) }
    } else preferred
    val priority = compareBy<DefaultNetworkCandidate<T>> { it.isActive }
        .thenBy { it.score }.thenBy { it.value == current }
    if (wifiFailover != null) {
        val (failedWifi, mobile) = wifiFailover
        val fallback = eligible.firstOrNull { it.value == mobile && it.isValidated }
        if (fallback != null) {
            // Android can report both Wi-Fi networks until onLost arrives for the old one.
            return eligible.filter {
                it.transport == ServerNetwork.WIFI && it.value != failedWifi &&
                    it.isValidated && !it.isCaptivePortal
            }.maxWithOrNull(priority) ?: fallback
        }
    }
    return eligible.filter { it.isValidated }.maxWithOrNull(priority)
        ?: eligible.filter { it.isActive }.maxByOrNull { it.score }
        ?: eligible.firstOrNull { it.value == current }
        ?: eligible.maxByOrNull { it.score }
}
