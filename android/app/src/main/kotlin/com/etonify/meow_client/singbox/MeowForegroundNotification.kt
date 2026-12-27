package com.etonify.meow_client.singbox

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import com.etonify.meow_client.MainActivity
import com.etonify.meow_client.MeowApplication
import com.etonify.meow_client.R
import com.etonify.meow_client.generated.notificationTrafficModeBoth
import com.etonify.meow_client.generated.notificationTrafficModeSpeed
import com.etonify.meow_client.generated.notificationTrafficModeTotal
import kotlin.math.max
import org.json.JSONObject

/**
 * Owns the foreground notification while a libbox runtime is active.
 *
 * The service, rather than Flutter, owns this state intentionally: a VPN
 * foreground service can outlive the Activity and Flutter engine. Flutter only
 * supplies the currently selected outbound and localized labels; transfer
 * speeds remain native status-stream values.
 */
internal class MeowForegroundNotification(
    private val service: Service,
    private val notificationId: Int,
    private val latencyTestRunner: ((UrlTestRequest, Boolean, (Result<Unit>) -> Unit) -> Unit)? = null,
) {
    companion object {
        const val CHANNEL_ID = "etonify_vpn_status"
        const val PROBE_CHANNEL_ID = "etonify_server_check"
        const val ACTION_REFRESH_LATENCY = "com.etonify.meow_client.singbox.REFRESH_LATENCY"

        private const val ACTION_REFRESH_REQUEST_CODE = 4201
        private const val ACTION_STOP_REQUEST_CODE = 4202
        private const val CONTENT_REQUEST_CODE = 4203
        private const val DEFAULT_LATENCY_TIMEOUT_MS = 20_000L
        private const val LATENCY_DOT_INTERVAL_MS = 700L
        private const val GROUP_LATENCY_CONCURRENCY = 3
        private const val MAX_GROUP_LATENCY_DEADLINE_MS = 120_000L
        private const val MAX_TEXT_LENGTH = 120
        private const val DEFAULT_TRAFFIC_REFRESH_SECONDS = 2
        private const val DEFAULT_PROBE_URL = "http://cp.cloudflare.com/"
        private const val PRESENTATION_PREFS = "meow_foreground_notification"
        private const val PREF_DETAILED = "detailed"
        private const val PREF_TRAFFIC_DISPLAY_MODE = "traffic_display_mode"
        private const val PREF_TRAFFIC_REFRESH_SECONDS = "traffic_refresh_seconds"
        private const val PREF_TITLE = "title"
        private const val PREF_LATENCY = "latency"
        private const val PREF_CONNECTED_TEXT = "connected_text"
        private const val PREF_CHECKING_TEXT = "checking_text"
        private const val PREF_UNAVAILABLE_TEXT = "unavailable_text"
        private const val PREF_TOTAL_LABEL = "total_label"
        private const val PREF_REFRESH_LABEL = "refresh_label"
        private const val PREF_STOP_LABEL = "stop_label"
        private const val PREF_URLTEST_GROUP = "urltest_group"
        private const val PREF_URLTEST_TARGET = "urltest_target"
        private const val PREF_URLTEST_PRIORITY = "urltest_priority"
        private const val PREF_URLTEST_EXCLUDE = "urltest_exclude"
        private const val PREF_URLTEST_URL = "urltest_url"
        private const val PREF_URLTEST_TIMEOUT = "urltest_timeout"
        private const val PREF_URLTEST_CONCURRENCY = "urltest_concurrency"
        private const val PREF_URLTEST_DEADLINE = "urltest_deadline"

        fun clearPersistedState(context: Context, notificationId: Int) {
            context.getSharedPreferences(PRESENTATION_PREFS, Context.MODE_PRIVATE)
                .edit()
                // Labels and display preferences also belong to the next
                // tile-only start. Only the old runtime's measurement expires.
                .remove(PREF_LATENCY)
                .apply()
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.cancel(notificationId)
        }

        fun savePresentation(context: Context, arguments: Map<*, *>) {
            persistPresentation(context, Presentation.fromArguments(arguments).copy(latencyMillis = null))
        }

        private fun persistPresentation(context: Context, value: Presentation) {
            val request = value.urlTestRequest
            context.getSharedPreferences(PRESENTATION_PREFS, Context.MODE_PRIVATE).edit().apply {
                putBoolean(PREF_DETAILED, value.detailed)
                putString(PREF_TRAFFIC_DISPLAY_MODE, value.trafficDisplayMode)
                putInt(PREF_TRAFFIC_REFRESH_SECONDS, value.trafficRefreshSeconds)
                putString(PREF_TITLE, value.title)
                putString(PREF_CONNECTED_TEXT, value.connectedText)
                putString(PREF_CHECKING_TEXT, value.checkingText)
                putString(PREF_UNAVAILABLE_TEXT, value.unavailableText)
                putString(PREF_TOTAL_LABEL, value.totalLabel)
                putString(PREF_REFRESH_LABEL, value.refreshLabel)
                putString(PREF_STOP_LABEL, value.stopLabel)
                if (value.latencyMillis == null) remove(PREF_LATENCY)
                else putLong(PREF_LATENCY, value.latencyMillis)
                if (request == null) {
                    remove(PREF_URLTEST_GROUP)
                    remove(PREF_URLTEST_TARGET)
                    remove(PREF_URLTEST_PRIORITY)
                    remove(PREF_URLTEST_EXCLUDE)
                    remove(PREF_URLTEST_URL)
                    remove(PREF_URLTEST_TIMEOUT)
                    remove(PREF_URLTEST_CONCURRENCY)
                    remove(PREF_URLTEST_DEADLINE)
                } else {
                    putString(PREF_URLTEST_GROUP, request.groupTag)
                    putString(PREF_URLTEST_TARGET, request.targetOutboundTag)
                    putString(PREF_URLTEST_PRIORITY, request.priorityOutboundTag)
                    putString(PREF_URLTEST_EXCLUDE, request.excludeOutboundTag)
                    putString(PREF_URLTEST_URL, request.url)
                    putInt(PREF_URLTEST_TIMEOUT, request.timeoutMillis)
                    putInt(PREF_URLTEST_CONCURRENCY, request.concurrency)
                    putInt(PREF_URLTEST_DEADLINE, request.deadlineMillis)
                }
                apply()
            }
        }
    }

    internal data class UrlTestRequest(
        val groupTag: String,
        val targetOutboundTag: String,
        val priorityOutboundTag: String,
        val excludeOutboundTag: String,
        val url: String,
        val timeoutMillis: Int,
        val concurrency: Int,
        val deadlineMillis: Int,
        val logicalSessionId: String = "",
    ) {
        companion object {
            fun fromArguments(arguments: Map<*, *>): UrlTestRequest? {
                fun text(key: String): String =
                    arguments[key]?.toString()?.trim()?.take(MAX_TEXT_LENGTH).orEmpty()
                fun tag(key: String): String = arguments[key]?.toString()?.trim().orEmpty()
                fun number(key: String, fallback: Int): Int =
                    (arguments[key] as? Number)?.toInt()?.takeIf { it > 0 } ?: fallback

                val target = tag("targetOutboundTag")
                val url = text("url")
                // Flutter also sends probe settings while disconnected. Keep
                // those settings even though there is no active target yet.
                if (url.isEmpty()) {
                    return null
                }
                val timeout = number("timeoutMillis", 5_000).coerceIn(1_000, 30_000)
                return UrlTestRequest(
                    groupTag = tag("groupTag").ifEmpty { "select" },
                    targetOutboundTag = target,
                    priorityOutboundTag = tag("priorityOutboundTag").ifEmpty { target },
                    excludeOutboundTag = tag("excludeOutboundTag"),
                    url = url,
                    timeoutMillis = timeout,
                    concurrency = number("concurrency", 1).coerceIn(1, 4),
                    deadlineMillis = number("deadlineMillis", timeout + 5_000)
                        .coerceIn(timeout, 35_000),
                )
            }
        }
    }

    private data class Presentation(
        val detailed: Boolean = true,
        val trafficDisplayMode: String = notificationTrafficModeSpeed,
        val trafficRefreshSeconds: Int = DEFAULT_TRAFFIC_REFRESH_SECONDS,
        val title: String = "",
        val latencyMillis: Long? = null,
        val connectedText: String = "VPN подключён",
        val checkingText: String = "...",
        val unavailableText: String = "Пинг недоступен",
        val totalLabel: String = "Всего трафика",
        val refreshLabel: String = "Проверить пинг",
        val stopLabel: String = "Остановить",
        val urlTestRequest: UrlTestRequest? = null,
    ) {
        companion object {
            fun fromArguments(arguments: Map<*, *>): Presentation {
                fun text(key: String, fallback: String): String =
                    arguments[key]?.toString()?.trim()?.take(MAX_TEXT_LENGTH)?.ifEmpty { fallback }
                        ?: fallback
                return Presentation(
                    detailed = arguments["detailed"] as? Boolean ?: true,
                    trafficDisplayMode = when (arguments["trafficDisplayMode"]?.toString()) {
                        notificationTrafficModeTotal -> notificationTrafficModeTotal
                        notificationTrafficModeBoth -> notificationTrafficModeBoth
                        else -> notificationTrafficModeSpeed
                    },
                    trafficRefreshSeconds = (arguments["trafficRefreshSeconds"] as? Number)?.toInt()
                        ?.coerceIn(1, 10) ?: DEFAULT_TRAFFIC_REFRESH_SECONDS,
                    title = text("title", ""),
                    latencyMillis = (arguments["latencyMillis"] as? Number)?.toLong()?.takeIf { it >= 0L },
                    connectedText = text("connectedText", "VPN подключён"),
                    checkingText = text("checkingText", "..."),
                    unavailableText = text("unavailableText", "Пинг недоступен"),
                    totalLabel = text("totalLabel", "Всего трафика"),
                    refreshLabel = text("refreshLabel", "Проверить пинг"),
                    stopLabel = text("stopLabel", "Остановить"),
                    urlTestRequest = UrlTestRequest.fromArguments(arguments),
                )
            }
        }
    }

    private val notificationManager =
        service.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    private val mainHandler = Handler(Looper.getMainLooper())
    private val presentationPrefs = service.getSharedPreferences(
        PRESENTATION_PREFS,
        Context.MODE_PRIVATE,
    )

    private var foregroundStarted = false
    private var notificationGeneration = 0L
    private var lifecycleStatus = "Starting"
    private var presentation = restorePresentation()
    private var uplinkTotal = 0L
    private var downlinkTotal = 0L
    private var trafficAvailable = false
    private var displayedUplink = 0L
    private var displayedDownlink = 0L
    private val trafficRateWindow = NotificationTrafficRateWindow()
    private var lastTotalsRefreshMillis: Long? = null
    private var screenInteractive = true
    private var lastRenderedTrafficText: String? = null
    private var refreshPending = false
    private var latencyChecking = false
    private var latencyDots = 1
    private var latencyDotsQueued = false
    private val advanceLatencyDots = Runnable {
        synchronized(this) {
            latencyDotsQueued = false
            if (canAnimateLatencyDotsLocked()) {
                latencyDots = latencyDots % 3 + 1
                refreshLocked()
            }
        }
    }
    private var latencyActionGeneration = 0L
    private var latencyActionStartedAtSeconds = 0L
    private var latencyActionInFlight = false
    private var measurementNotBeforeSeconds = 0L
    private var historyNotBeforeSeconds = 0L
    private var displayedMeasurementMillis = 0L
    private var latencyDeadlineExpired = false
    private var lastGroupsRevision = 0L
    private class RecoverySelectionLookup(val onReady: () -> Unit) {
        var readyPosted = false
    }
    private var pendingSelectionLookup: Any? = null
    private var latencyTimeoutRunnable: Runnable? = null
    private class GroupLatencyAction(val tag: String, val resultsThroughElapsedMillis: Long) {
        val measurements = mutableMapOf<String, GroupLatencyMeasurement>()
    }
    private data class GroupLatencyMeasurement(val delay: Long?, val measuredAt: Long, val revision: Long)
    private data class LatencyActionContext(
        val runtime: Long, val network: Long, val selection: Long, val target: String,
        val startedAtMillis: Long, val minimumRevision: Long, val requestId: String,
        val autoGroup: GroupLatencyAction?,
    )
    private var latencyActionContext: LatencyActionContext? = null
    private val latencyCompletionObservers = mutableListOf<(NetworkHandoverProbeOutcome) -> Unit>()
    private data class RecoveryGroupProbe(
        val requestId: String,
        val startedAtMillis: Long,
        val timeout: Runnable,
        val onComplete: (NetworkHandoverProbeOutcome) -> Unit,
        val action: GroupLatencyAction,
    )
    private var recoveryGroupCompletion: RecoveryGroupProbe? = null
    private var recentRecoveryGroupAction: GroupLatencyAction? = null
    private data class Outbound(
        val type: String,
        val members: List<String>,
        val defaultTag: String,
    )
    private var configuredOutbounds: Map<String, Outbound>? = null
    private var rootOutboundTag = "select"
    private var selectedOutbounds: Map<String, String> = emptyMap()
    private var selectedOutboundsReady = false
    private var startupRuntimeGeneration = 0L
    private var startupNetworkGeneration = 0L
    private var tileStartup = false
    private var startupMeasurementFinished = false
    @Volatile private var selectionEpoch = 0L
    val currentSelectionEpoch: Long get() = selectionEpoch
    private var nativeStartupToken: Long? = null
    private data class ClientStartupRequest(
        val id: Long, val runtime: Long, val network: Long,
        val group: String, val target: String, val included: List<String>, val excluded: String,
        var ownershipToken: Long? = null,
        val logicalSessionId: String = "",
    )
    private var clientStartupRequest: ClientStartupRequest? = null
    private var clientRequestSequence = 0L
    private val startupOwnership = StartupLatencyOwnership()

    fun buildForForeground(status: String): Notification {
        synchronized(this) {
            val trafficWasVisible = trafficVisibleLocked()
            if (status != lifecycleStatus && status in setOf("Starting", "Restarting", "Reloading")) {
                configuredOutbounds = null
                selectedOutbounds = emptyMap()
                selectedOutboundsReady = false
                clientStartupRequest = null
            }
            if (status == "Connected" && lifecycleStatus != "Connected") {
                restoreCurrentPingTarget()
            }
            lifecycleStatus = status
            if (status in setOf("Starting", "Restarting", "Reloading", "Stopping")) {
                cancelLatencyObserversLocked()
                pendingSelectionLookup = null
                startupRuntimeGeneration = 0L
                uplinkTotal = 0L
                downlinkTotal = 0L
                trafficAvailable = false
                resetTrafficRateLocked()
                startupOwnership.update(0L, startupNetworkGeneration, "", false, tileStartup)
            }
            if (!foregroundStarted) {
                notificationGeneration++
            }
            foregroundStarted = true
            syncLatencyDotsLocked()
            if (trafficWasVisible != trafficVisibleLocked()) resetTrafficRateLocked()
            ensureChannel()
            return buildNotification()
        }
    }

    fun updatePresentation(arguments: Map<*, *>): Boolean {
        synchronized(this) {
            val previous = presentation
            val trafficWasVisible = trafficVisibleLocked()
            val incoming = Presentation.fromArguments(arguments)
            if (foregroundStarted && lifecycleStatus == "Connected") {
                val oldTarget = previous.urlTestRequest?.targetOutboundTag.orEmpty()
                val nativeTarget = resolveCurrentPingTarget()
                val target = if (startupRuntimeGeneration > 0L || selectedOutboundsReady ||
                    incoming.urlTestRequest?.targetOutboundTag.isNullOrEmpty()
                ) nativeTarget else incoming.urlTestRequest.targetOutboundTag
                val request = (incoming.urlTestRequest ?: previous.urlTestRequest)?.copy(
                    targetOutboundTag = target, priorityOutboundTag = target, excludeOutboundTag = "",
                )
                val canUseFlutterLatency = startupRuntimeGeneration <= 0L &&
                    incoming.urlTestRequest?.targetOutboundTag == target &&
                    (target != oldTarget || displayedMeasurementMillis == 0L)
                presentation = incoming.copy(
                    urlTestRequest = request,
                    latencyMillis = incoming.latencyMillis.takeIf { canUseFlutterLatency }
                        ?: previous.latencyMillis.takeIf { target == oldTarget },
                )
                // UI attachment commonly has no runtime target yet. It changes
                // labels/settings, not the native leaf's in-flight ownership.
                if (target != oldTarget || request == null) setPingTarget(target, clearMeasurement = true)
                updateStartupContext()
            } else {
                presentation = incoming
            }
            persistPresentation(presentation)
            val changedTrafficMode = previous.trafficDisplayMode != presentation.trafficDisplayMode
            if (trafficWasVisible != trafficVisibleLocked() || changedTrafficMode) {
                resetTrafficRateLocked()
            } else {
                trafficRateWindow.requestImmediateEmission()
                lastTotalsRefreshMillis = null
            }
            refreshLocked()
        }
        return true
    }

    @Suppress("UNUSED_PARAMETER")
    fun updateTraffic(
        uplink: Long,
        downlink: Long,
        uplinkTotal: Long,
        downlinkTotal: Long,
        trafficAvailable: Boolean,
        runtimeGeneration: Long,
    ) {
        synchronized(this) {
            if (runtimeGeneration <= 0L || runtimeGeneration != startupRuntimeGeneration) return
            this.uplinkTotal = uplinkTotal
            this.downlinkTotal = downlinkTotal
            this.trafficAvailable = trafficAvailable
            if (!trafficVisibleLocked()) return

            val now = SystemClock.elapsedRealtime()
            val refreshInterval = presentation.trafficRefreshSeconds * 1_000L
            if (presentation.trafficDisplayMode == notificationTrafficModeTotal) {
                val lastRefresh = lastTotalsRefreshMillis
                if (lastRefresh == null || now - lastRefresh >= refreshInterval) {
                    lastTotalsRefreshMillis = now
                    refreshTrafficLocked()
                }
                return
            }
            val rate = trafficRateWindow.update(
                uplinkTotal = uplinkTotal,
                downlinkTotal = downlinkTotal,
                trafficAvailable = trafficAvailable,
                nowMillis = now,
                refreshIntervalMillis = refreshInterval,
            )
            if (rate != null) {
                displayedUplink = rate.uplinkBytesPerSecond
                displayedDownlink = rate.downlinkBytesPerSecond
                refreshTrafficLocked()
            }
        }
    }

    @Synchronized
    fun setScreenInteractive(value: Boolean) {
        if (screenInteractive == value) return
        screenInteractive = value
        syncLatencyDotsLocked()
        resetTrafficRateLocked()
        refreshTrafficLocked()
    }

    @Synchronized
    fun requiresTrafficSamples(): Boolean = trafficVisibleLocked()

    private fun trafficVisibleLocked(): Boolean =
        foregroundStarted && screenInteractive && lifecycleStatus == "Connected" && presentation.detailed

    private fun resetTrafficRateLocked() {
        trafficRateWindow.reset()
        lastTotalsRefreshMillis = null
        displayedUplink = 0L
        displayedDownlink = 0L
    }

    private fun refreshTrafficLocked() {
        if (trafficVisibleLocked() && lastRenderedTrafficText != detailedContent()) refreshLocked()
    }

    fun stopAndClear() {
        stopPublishing()
        synchronized(this) {
            presentation = presentation.copy(latencyMillis = null)
        }
        clearPersistedState(service, notificationId)
    }

    fun stopPublishing() {
        val timeoutCallback = synchronized(this) { deactivateLocked() }
        if (timeoutCallback != null) {
            mainHandler.removeCallbacks(timeoutCallback)
        }
    }

    private fun deactivateLocked(): Runnable? {
        cancelLatencyObserversLocked()
        pendingSelectionLookup = null
        foregroundStarted = false
        syncLatencyDotsLocked()
        notificationGeneration++
        refreshPending = false
        latencyChecking = false
        latencyDeadlineExpired = false
        latencyActionInFlight = false
        latencyActionGeneration++
        startupRuntimeGeneration = 0L
        startupOwnership.update(0L, 0L, "", false, false)
        val pendingTimeout = latencyTimeoutRunnable
        latencyTimeoutRunnable = null
        uplinkTotal = 0L
        downlinkTotal = 0L
        trafficAvailable = false
        resetTrafficRateLocked()
        lastRenderedTrafficText = null
        return pendingTimeout
    }

    fun onUrlTestResult(
        tag: String?,
        delayMillis: Long,
        timeSeconds: Long,
        status: String?,
        runtimeGeneration: Long? = null,
        networkGeneration: Long? = null,
        measuredAtMillis: Long = timeSeconds * 1_000L,
        revision: Long = 0L,
        sessionId: Long = 0L,
        error: String = "",
        selectionEpoch: Long? = null,
        logicalSessionId: String = "",
    ) {
        val normalizedTag = tag?.trim().orEmpty()
        synchronized(this) {
            val request = presentation.urlTestRequest ?: return
            if (runtimeGeneration != null && runtimeGeneration != startupRuntimeGeneration) return
            if (networkGeneration != null && networkGeneration != startupNetworkGeneration) return
            val attributed = runtimeGeneration != null && networkGeneration != null && revision > 0L && sessionId > 0L
            val context = latencyActionContext
            val manualGroupResult = attributed && context?.autoGroup != null &&
                context.requestId == logicalSessionId && measuredAtMillis >= context.startedAtMillis &&
                latencyContextCurrentLocked(context)
            val recoveryGroup = recoveryGroupCompletion?.takeIf {
                attributed && it.requestId == logicalSessionId && measuredAtMillis >= it.startedAtMillis
            }
            val groupResult = manualGroupResult || recoveryGroup != null
            val measuredDelay = delayMillis.takeIf { it > 0L && status != "unavailable" }
            val isMeasurement = measuredDelay != null || status == "unavailable"
            if (groupResult && isMeasurement && normalizedTag.isNotEmpty()) {
                val measurements = recoveryGroup?.action?.measurements ?: checkNotNull(context?.autoGroup).measurements
                if ((measurements[normalizedTag]?.revision ?: 0L) < revision) {
                    measurements[normalizedTag] = GroupLatencyMeasurement(measuredDelay, measuredAtMillis, revision)
                }
            }
            if (!groupResult && selectionEpoch != null && selectionEpoch != this.selectionEpoch) return
            // Legacy group timestamps have only second precision and cannot
            // distinguish A -> B -> A. Only attributed deltas may repaint
            // after an authoritative selected leaf has changed.
            if (selectionEpoch == null && this.selectionEpoch > 0L) return
            if (!foregroundStarted || lifecycleStatus != "Connected" || normalizedTag != request.targetOutboundTag ||
                (startupRuntimeGeneration > 0L && !selectedOutboundsReady)
            ) {
                return
            }
            val actionStartedAtSeconds = if (latencyActionInFlight) latencyActionStartedAtSeconds else measurementNotBeforeSeconds
            // Cached group snapshots are often delivered immediately after an
            // Activity reattaches. Do not paint one as the answer to a fresh
            // notification action; the core timestamp must be newer than the
            // tap that started this targeted URLTest.
            if (!groupResult && (timeSeconds <= 0L || timeSeconds < actionStartedAtSeconds)) {
                return
            }
            val recoveryPending = latencyCompletionObservers.isNotEmpty()
            val ownsRecovery = recoveryPending && attributed && selectionEpoch != null && context != null &&
                context.runtime == runtimeGeneration && context.network == networkGeneration &&
                context.selection == selectionEpoch && context.target == normalizedTag &&
                context.requestId == logicalSessionId && measuredAtMillis >= context.startedAtMillis &&
                revision > context.minimumRevision
            val terminalRecovery = ownsRecovery &&
                (status == "unavailable" || status == "cancelled" || (status == "available" && delayMillis > 0L))
            if (terminalRecovery) {
                when (status) {
                    "cancelled" -> dispatchLatencyCompletionLocked(NetworkHandoverProbeOutcome.INCONCLUSIVE)
                    "unavailable" -> dispatchLatencyCompletionLocked(NetworkHandoverProbeOutcome.UNHEALTHY)
                    else -> dispatchLatencyCompletionLocked(NetworkHandoverProbeOutcome.HEALTHY)
                }
            }
            val ownsLeafAction = attributed && context != null &&
                context.requestId == logicalSessionId && measuredAtMillis >= context.startedAtMillis &&
                revision > context.minimumRevision
            if (context?.autoGroup == null &&
                (terminalRecovery || (!recoveryPending &&
                    (ownsLeafAction || (nativeStartupToken != null && attributed))))
            ) {
                latencyActionInFlight = false
                latencyChecking = false
                latencyTimeoutRunnable?.let(mainHandler::removeCallbacks)
                latencyTimeoutRunnable = null
            }
            if (measuredAtMillis >= displayedMeasurementMillis && isMeasurement) {
                displayedMeasurementMillis = measuredAtMillis
                presentation = presentation.copy(latencyMillis = measuredDelay)
            }
            // CommandGroup snapshots have no request identity/revision. They
            // may repaint, but only a real attributed delta can own startup.
            if (attributed) {
                startupOwnership.clientRequest(true)
                if (startupOwnership.complete(
                startupRuntimeGeneration, startupNetworkGeneration, normalizedTag,
                delayMillis.takeIf { it > 0L }, measuredAtMillis, status.orEmpty(), revision, sessionId, error,
                if (groupResult) this.selectionEpoch else selectionEpoch ?: this.selectionEpoch,
                )) startupMeasurementFinished = true
                if (isMeasurement || clientStartupRequest?.logicalSessionId == logicalSessionId) {
                    clientStartupRequest = null
                }
            }
            persistPresentation(presentation)
            refreshLocked()
        }
    }

    internal fun requestManualLatencyRefresh(
        querySelection: ((Result<Map<String, Any?>>) -> Unit) -> Unit = SingboxController::querySelectedOutbounds,
    ): Boolean {
        val lookup = synchronized(this) {
            if (pendingSelectionLookup != null) return false
            if (!foregroundStarted || lifecycleStatus != "Connected") return false
            if (startupRuntimeGeneration <= 0L || selectedOutboundsReady || selectedAutoGroup() != null) {
                null
            } else {
                Any().also {
                    pendingSelectionLookup = it
                    refreshLocked()
                }
            }
        }
        if (lookup == null) return requestLatencyRefresh(explicit = true)
        querySelection { result ->
            val ready = synchronized(this) {
                if (pendingSelectionLookup !== lookup) return@querySelection
                applyPingSelectionSnapshotLocked(result.getOrNull())
                (selectedOutboundsReady || selectedAutoGroup() != null).also { ready ->
                    if (!ready) {
                        pendingSelectionLookup = null
                        refreshLocked()
                    }
                }
            }
            if (ready) requestLatencyRefresh(explicit = true, selectionLookup = lookup)
        }
        return true
    }

    private fun applyPingSelectionSnapshotLocked(snapshot: Map<String, Any?>?) {
        if (snapshot == null || selectedOutboundsReady || selectedAutoGroup() != null ||
            snapshot["runtimeGeneration"] != startupRuntimeGeneration ||
            snapshot["networkGeneration"] != startupNetworkGeneration
        ) return
        val selections = (snapshot["selectedOutbounds"] as? Map<*, *>)?.entries.orEmpty()
            .mapNotNull { (tag, member) ->
                if (tag is String && member is String) tag to member else null
            }.toMap()
        val committed = SingboxController.committedNetworkServerTag(startupRuntimeGeneration, startupNetworkGeneration)
        if (committed != null && selections["select"] != committed) return
        updateSelectedOutbounds(selections, startProbe = false)
    }

    internal fun requestLatencyRefresh(
        startup: Boolean = false,
        recoveryRequest: UrlTestRequest? = null,
        canDispatch: () -> Boolean = { true },
        explicit: Boolean = false,
        selectionLookup: Any? = null,
        onComplete: ((NetworkHandoverProbeOutcome) -> Unit)? = null,
    ): Boolean {
        val request: UrlTestRequest
        val actionGeneration: Long
        val timeoutCallback: Runnable
        val autoGroup: String?
        synchronized(this) {
            if (pendingSelectionLookup !== selectionLookup) return false
            if (selectionLookup != null) {
                pendingSelectionLookup = null
                refreshLocked()
            }
            val selectedRequest = presentation.urlTestRequest ?: return false
            if (recoveryRequest != null && recoveryProbeRequest() != recoveryRequest) return false
            autoGroup = if (!startup && recoveryRequest == null && onComplete == null) selectedAutoGroup() else null
            if (!foregroundStarted || lifecycleStatus != "Connected" ||
                (autoGroup == null && (selectedRequest.targetOutboundTag.isEmpty() ||
                    (startupRuntimeGeneration > 0L && !selectedOutboundsReady)))
            ) {
                return false
            }
            if (latencyActionInFlight) {
                val context = latencyActionContext
                if (explicit && autoGroup != null && nativeStartupToken != null) {
                    completeLatencyAction(latencyActionGeneration)
                } else {
                    if (recoveryRequest != null || onComplete == null || context == null || context.autoGroup != null ||
                        !latencyContextCurrentLocked(context)
                    ) return false
                    latencyCompletionObservers += onComplete
                    return true
                }
            }
            if (onComplete != null && tileStartup && clientStartupRequest?.let {
                    it.runtime == startupRuntimeGeneration && it.network == startupNetworkGeneration &&
                        coversPingTarget(it.group, it.target, it.included, it.excluded)
                } == true) return false
            latencyActionInFlight = true
            latencyChecking = true
            latencyDeadlineExpired = false
            if (!startup) nativeStartupToken = null
            actionGeneration = ++latencyActionGeneration
            val startedAt = System.currentTimeMillis()
            latencyActionStartedAtSeconds = startedAt / 1_000L
            val probe = if (autoGroup == null) selectedRequest else groupLatencyRequest(autoGroup, selectedRequest)
            request = probe.copy(logicalSessionId = "notification-${java.util.UUID.randomUUID()}")
            latencyActionContext = LatencyActionContext(
                startupRuntimeGeneration, startupNetworkGeneration, selectionEpoch, selectedRequest.targetOutboundTag,
                startedAt, SingboxController.cachedNotificationLatency(selectedRequest.targetOutboundTag,
                    startupRuntimeGeneration, startupNetworkGeneration, selectionEpoch)?.revision ?: 0L,
                request.logicalSessionId,
                autoGroup?.let {
                    GroupLatencyAction(it, SystemClock.elapsedRealtime() + request.deadlineMillis + 1_000L)
                },
            )
            latencyCompletionObservers.clear()
            onComplete?.let(latencyCompletionObservers::add)
            latencyTimeoutRunnable?.let(mainHandler::removeCallbacks)
            timeoutCallback = Runnable { completeLatencyAction(actionGeneration, deadlineExpired = true) }
            latencyTimeoutRunnable = timeoutCallback
            refreshLocked()
        }
        mainHandler.postDelayed(
            timeoutCallback,
            (if (autoGroup == null) request.timeoutMillis.toLong() else request.deadlineMillis.toLong()) + 1_000L,
        )
        val callback: (Result<Unit>) -> Unit = { result ->
            if (result.isFailure) completeLatencyAction(actionGeneration)
        }
        val dispatchCurrent = {
            canDispatch() && synchronized(this) {
                latencyActionInFlight && latencyActionGeneration == actionGeneration &&
                    latencyActionContext?.let(::latencyContextCurrentLocked) == true &&
                    presentation.urlTestRequest?.url == request.url &&
                    presentation.urlTestRequest?.timeoutMillis == request.timeoutMillis
            }
        }
        val runner = latencyTestRunner
        try {
            if (!dispatchCurrent()) {
                completeLatencyAction(actionGeneration)
            } else if (runner != null) {
                runner(request, !startup, callback)
            } else SingboxController.urlTest(
                groupTag = request.groupTag,
                targetOutboundTag = request.targetOutboundTag,
                priorityOutboundTag = request.priorityOutboundTag,
                excludeOutboundTag = request.excludeOutboundTag,
                url = request.url,
                timeoutMillis = request.timeoutMillis,
                concurrency = request.concurrency,
                deadlineMillis = request.deadlineMillis,
                force = !startup,
                logicalSessionId = request.logicalSessionId,
                notificationStartup = startup,
                notificationStartupToken = if (startup) nativeStartupToken ?: 0L else 0L,
                canDispatch = dispatchCurrent,
                callback = callback,
            )
        } catch (_: Exception) {
            completeLatencyAction(actionGeneration)
        }
        return true
    }

    internal fun recoveryProbeRequest(): UrlTestRequest? = synchronized(this) {
        presentation.urlTestRequest?.takeIf {
            foregroundStarted && lifecycleStatus == "Connected" && selectedOutboundsReady &&
                hasAuthoritativePingTarget() && it.targetOutboundTag.isNotEmpty()
        }
    }

    internal fun requestRecoveryProbeWhenReady(
        runtime: Long,
        network: Long,
        isCurrent: () -> Boolean,
        querySelection: ((Result<Map<String, Any?>>) -> Unit) -> Unit = SingboxController::querySelectedOutbounds,
        onComplete: (NetworkHandoverProbeOutcome) -> Unit,
    ): Boolean {
        if (!isCurrent()) return false
        fun finishLookup(lookup: RecoverySelectionLookup, snapshot: Map<String, Any?>?) {
            val current = isCurrent()
            val selection = synchronized(this) {
                if (pendingSelectionLookup !== lookup) return
                pendingSelectionLookup = null
                if (current) applyPingSelectionSnapshotLocked(snapshot)
                refreshLocked()
                selectionEpoch
            }
            if (current && !requestRecoveryProbe(runtime, network, selection, isCurrent, onComplete) && isCurrent()) {
                onComplete(NetworkHandoverProbeOutcome.INCONCLUSIVE)
            }
        }
        val lookup = synchronized(this) {
            if (!foregroundStarted || lifecycleStatus != "Connected" ||
                runtime != startupRuntimeGeneration || network != startupNetworkGeneration || pendingSelectionLookup != null
            ) return false
            if (selectedOutboundsReady || selectedAutoGroup() != null) {
                null
            } else {
                lateinit var lookup: RecoverySelectionLookup
                lookup = RecoverySelectionLookup { finishLookup(lookup, null) }
                pendingSelectionLookup = lookup
                refreshLocked()
                lookup
            }
        }
        if (lookup == null) {
            return requestRecoveryProbe(runtime, network, currentSelectionEpoch, isCurrent, onComplete)
        }
        querySelection { result -> finishLookup(lookup, result.getOrNull()) }
        return true
    }

    internal fun requestRecoveryProbe(
        runtime: Long,
        network: Long,
        selection: Long,
        isCurrent: () -> Boolean,
        onComplete: (NetworkHandoverProbeOutcome) -> Unit,
    ): Boolean {
        if (!isCurrent()) return false
        val request = synchronized(this) {
            if (!foregroundStarted || lifecycleStatus != "Connected" ||
                runtime != startupRuntimeGeneration || network != startupNetworkGeneration ||
                selection != selectionEpoch
            ) return false
            val current = presentation.urlTestRequest ?: return false
            val autoGroup = selectedAutoGroup() ?: return@synchronized recoveryProbeRequest() ?: return false
            groupLatencyRequest(autoGroup, current).copy(
                logicalSessionId = "recovery-${java.util.UUID.randomUUID()}",
            )
        }
        if (request.targetOutboundTag.isNotEmpty()) {
            val canDispatch = { isCurrent() && recoveryProbeRequest() == request }
            if (!canDispatch()) return false
            return requestLatencyRefresh(recoveryRequest = request, canDispatch = canDispatch) { outcome ->
                if (canDispatch()) onComplete(outcome)
            }
        }
        val canDispatch = {
            isCurrent() && synchronized(this) {
                foregroundStarted && lifecycleStatus == "Connected" &&
                    runtime == startupRuntimeGeneration && network == startupNetworkGeneration &&
                    selectedAutoGroup() == request.groupTag &&
                    presentation.urlTestRequest?.url == request.url &&
                    presentation.urlTestRequest?.timeoutMillis == request.timeoutMillis
            }
        }
        val onDispatched: (Result<Unit>) -> Unit = { result ->
            MeowDiagnostics.log(
                "MeowForegroundNotification",
                "auto-group probe group=${request.groupTag} accepted=${result.isSuccess}",
            )
            if (result.isFailure) {
                completeRecoveryGroup(request.logicalSessionId, NetworkHandoverProbeOutcome.INCONCLUSIVE)
            }
        }
        if (!canDispatch()) return false
        synchronized(this) {
            if (recoveryGroupCompletion != null) return false
            val timeout = Runnable {
                completeRecoveryGroup(request.logicalSessionId, NetworkHandoverProbeOutcome.INCONCLUSIVE, timedOut = true)
            }
            recoveryGroupCompletion = RecoveryGroupProbe(
                request.logicalSessionId, System.currentTimeMillis(), timeout,
                { outcome -> if (canDispatch()) onComplete(outcome) },
                GroupLatencyAction(request.groupTag, SystemClock.elapsedRealtime() + request.deadlineMillis + 1_000L),
            )
            recentRecoveryGroupAction = null
            mainHandler.postDelayed(timeout, request.deadlineMillis.toLong() + 1_000L)
            refreshLocked()
        }
        val runner = latencyTestRunner
        if (runner != null) {
            runner(request, false, onDispatched)
            return true
        }
        SingboxController.urlTest(
            groupTag = request.groupTag,
            targetOutboundTag = request.targetOutboundTag,
            priorityOutboundTag = request.priorityOutboundTag,
            excludeOutboundTag = request.excludeOutboundTag,
            url = request.url,
            timeoutMillis = request.timeoutMillis,
            concurrency = request.concurrency,
            deadlineMillis = request.deadlineMillis,
            force = false,
            logicalSessionId = request.logicalSessionId,
            canDispatch = canDispatch,
            callback = onDispatched,
        )
        return true
    }

    private fun selectedAutoGroup(): String? {
        var tag = rootOutboundTag
        val visited = mutableSetOf<String>()
        while (visited.add(tag)) {
            val outbound = configuredOutbounds?.get(tag) ?: return null
            when (outbound.type) {
                "urltest", "profile-balancer" -> return tag
                "selector", "profile" -> Unit
                else -> return null
            }
            tag = selectedOutbounds[tag]?.takeIf { it in outbound.members } ?: return null
        }
        return null
    }

    private fun groupLatencyRequest(group: String, request: UrlTestRequest): UrlTestRequest {
        val outbounds = configuredOutbounds.orEmpty()
        val pending = ArrayDeque<String>().apply { add(group) }
        val visited = mutableSetOf<String>()
        var candidates = 0
        while (pending.isNotEmpty()) {
            val tag = pending.removeLast()
            if (!visited.add(tag)) continue
            val outbound = outbounds[tag] ?: continue
            when (outbound.type) {
                "selector", "urltest", "profile", "profile-balancer" -> pending.addAll(outbound.members)
                "direct", "block", "dns", "" -> Unit
                else -> candidates++
            }
        }
        val batches = (candidates + GROUP_LATENCY_CONCURRENCY - 1) / GROUP_LATENCY_CONCURRENCY
        val budget = batches.toLong() * request.timeoutMillis + 1_000L
        return request.copy(
            groupTag = group,
            targetOutboundTag = "",
            priorityOutboundTag = request.targetOutboundTag.takeIf { selectedOutboundsReady }.orEmpty(),
            excludeOutboundTag = "",
            concurrency = GROUP_LATENCY_CONCURRENCY,
            deadlineMillis = maxOf(DEFAULT_LATENCY_TIMEOUT_MS, request.deadlineMillis.toLong(), budget)
                .coerceAtMost(MAX_GROUP_LATENCY_DEADLINE_MS).toInt(),
        )
    }

    private fun latencyContextCurrentLocked(context: LatencyActionContext): Boolean =
        foregroundStarted && lifecycleStatus == "Connected" && context.runtime == startupRuntimeGeneration &&
            context.network == startupNetworkGeneration && (if (context.autoGroup != null) {
                context.autoGroup.tag == selectedAutoGroup() &&
                    SystemClock.elapsedRealtime() <= context.autoGroup.resultsThroughElapsedMillis
            } else {
                context.selection == selectionEpoch && context.target == presentation.urlTestRequest?.targetOutboundTag
            })

    private fun cancelLatencyObserversLocked(preserveRecoveryGroup: Boolean = false) {
        latencyCompletionObservers.clear()
        latencyActionContext = null
        if (!preserveRecoveryGroup) {
            recoveryGroupCompletion?.timeout?.let(mainHandler::removeCallbacks)
            recoveryGroupCompletion = null
            recentRecoveryGroupAction = null
        }
    }

    private fun dispatchLatencyCompletionLocked(outcome: NetworkHandoverProbeOutcome) {
        val context = latencyActionContext ?: return
        val generation = latencyActionGeneration
        val observers = latencyCompletionObservers.toList()
        latencyCompletionObservers.clear()
        if (observers.isEmpty()) return
        mainHandler.post {
            val valid = synchronized(this) {
                generation == latencyActionGeneration && latencyActionContext === context &&
                    latencyContextCurrentLocked(context)
            }
            if (valid) observers.forEach { it(outcome) }
        }
    }

    private fun completeLatencyAction(actionGeneration: Long, deadlineExpired: Boolean = false) {
        synchronized(this) {
            if (!latencyActionInFlight || latencyActionGeneration != actionGeneration) {
                return
            }
            latencyActionInFlight = false
            latencyChecking = false
            latencyDeadlineExpired = deadlineExpired
            dispatchLatencyCompletionLocked(NetworkHandoverProbeOutcome.INCONCLUSIVE)
            nativeStartupToken?.let { token ->
                // Dispatch failure and no-result deadline both release the
                // lease without inventing a core measurement. Later client
                // work may join the original non-force core request safely.
                startupOwnership.nativeFailed(token)
                startupMeasurementFinished = true
            }
            nativeStartupToken = null
            latencyTimeoutRunnable?.let(mainHandler::removeCallbacks)
            latencyTimeoutRunnable = null
            refreshLocked()
        }
    }

    private fun restorePresentation(): Presentation {
        fun text(key: String, fallback: String): String =
            presentationPrefs.getString(key, fallback)
                ?.trim()
                ?.take(MAX_TEXT_LENGTH)
                ?.ifEmpty { fallback }
                ?: fallback
        fun value(key: String, fallback: Int): Int =
            presentationPrefs.getInt(key, fallback)
        fun tag(key: String, fallback: String): String =
            presentationPrefs.getString(key, fallback)?.trim()?.ifEmpty { fallback } ?: fallback

        val target = tag(PREF_URLTEST_TARGET, "")
        val url = text(PREF_URLTEST_URL, "")
        val request = if (url.isEmpty()) {
            null
        } else {
            val timeout = value(PREF_URLTEST_TIMEOUT, 5_000).coerceIn(1_000, 30_000)
            UrlTestRequest(
                groupTag = tag(PREF_URLTEST_GROUP, "select"),
                targetOutboundTag = target,
                priorityOutboundTag = tag(PREF_URLTEST_PRIORITY, target),
                excludeOutboundTag = tag(PREF_URLTEST_EXCLUDE, ""),
                url = url,
                timeoutMillis = timeout,
                concurrency = value(PREF_URLTEST_CONCURRENCY, 1).coerceIn(1, 4),
                deadlineMillis = value(PREF_URLTEST_DEADLINE, timeout + 5_000)
                    .coerceIn(timeout, 35_000),
            )
        }
        return Presentation(
            detailed = presentationPrefs.getBoolean(PREF_DETAILED, true),
            trafficDisplayMode = when (text(PREF_TRAFFIC_DISPLAY_MODE, notificationTrafficModeSpeed)) {
                notificationTrafficModeTotal -> notificationTrafficModeTotal
                notificationTrafficModeBoth -> notificationTrafficModeBoth
                else -> notificationTrafficModeSpeed
            },
            trafficRefreshSeconds = value(
                PREF_TRAFFIC_REFRESH_SECONDS,
                DEFAULT_TRAFFIC_REFRESH_SECONDS,
            ).coerceIn(1, 10),
            title = text(PREF_TITLE, ""),
            latencyMillis = if (presentationPrefs.contains(PREF_LATENCY)) {
                presentationPrefs.getLong(PREF_LATENCY, -1L).takeIf { it >= 0L }
            } else {
                null
            },
            connectedText = text(PREF_CONNECTED_TEXT, "VPN подключён"),
            checkingText = text(PREF_CHECKING_TEXT, "..."),
            unavailableText = text(PREF_UNAVAILABLE_TEXT, "Пинг недоступен"),
            totalLabel = text(PREF_TOTAL_LABEL, "Всего трафика"),
            refreshLabel = text(PREF_REFRESH_LABEL, "Проверить пинг"),
            stopLabel = text(PREF_STOP_LABEL, "Остановить"),
            urlTestRequest = request,
        )
    }

    private fun persistPresentation(value: Presentation) {
        persistPresentation(service, value)
    }

    private fun restoreCurrentPingTarget() {
        if (configuredOutbounds == null) {
            val config = runCatching { JSONObject(MeowApplication.configFile.readText()) }.getOrNull()
            val outbounds = config?.optJSONArray("outbounds")
            val byTag = mutableMapOf<String, Outbound>()
            if (outbounds != null) for (index in 0 until outbounds.length()) {
                val outbound = outbounds.optJSONObject(index) ?: continue
                val members = outbound.optJSONArray("outbounds")
                val type = outbound.optString("type")
                val defaultTag = outbound.optString("default")
                val selectableMembers = buildList {
                    for (member in 0 until (members?.length() ?: 0)) {
                        members?.optString(member)?.takeIf(String::isNotBlank)?.let(::add)
                    }
                    when (type) {
                        "profile" -> {
                            defaultTag.takeIf(String::isNotBlank)?.let(::add)
                            val rules = outbound.optJSONArray("rules")
                            for (rule in 0 until (rules?.length() ?: 0)) {
                                rules?.optJSONObject(rule)?.optString("outbound")
                                    ?.takeIf(String::isNotBlank)?.let(::add)
                            }
                        }
                        "profile-balancer" -> outbound.optString("fallback")
                            .takeIf(String::isNotBlank)?.let(::add)
                    }
                }
                byTag[outbound.optString("tag")] = Outbound(
                    type = type,
                    members = selectableMembers,
                    defaultTag = defaultTag,
                )
            }
            // Retain only selection metadata, not credentials or the full JSON.
            configuredOutbounds = byTag
            rootOutboundTag = if (byTag.containsKey("select")) "select" else
                config?.optJSONObject("route")?.optString("final").orEmpty()
        }
        setPingTarget(resolveCurrentPingTarget(), clearMeasurement = true)
    }

    private fun resolveCurrentPingTarget(allowFallback: Boolean = startupRuntimeGeneration <= 0L): String {
        var tag = rootOutboundTag
        val visited = mutableSetOf<String>()
        while (tag.isNotEmpty() && visited.add(tag)) {
            val outbound = configuredOutbounds?.get(tag) ?: break
            when (outbound.type) {
                "selector", "urltest", "profile", "profile-balancer" -> {
                    tag = selectedOutbounds[tag]?.takeIf { it in outbound.members }
                        ?: if (allowFallback) outbound.defaultTag.takeIf { it in outbound.members }
                            ?: outbound.members.firstOrNull().orEmpty()
                        else return ""
                }
                "direct", "block", "dns", "" -> break
                else -> return tag
            }
        }
        return ""
    }

    private fun setPingTarget(target: String, clearMeasurement: Boolean): Boolean {
        val oldRequest = presentation.urlTestRequest
        if (!clearMeasurement && target == oldRequest?.targetOutboundTag.orEmpty()) return false
        val request = oldRequest?.copy(
            targetOutboundTag = target,
            priorityOutboundTag = target,
            excludeOutboundTag = "",
        ) ?: target.takeIf { it.isNotEmpty() }?.let {
            // Outbound tags are identifiers, not display labels. Abbreviating
            // a long provider tag would address a nonexistent core outbound.
            UrlTestRequest(
                groupTag = "select",
                targetOutboundTag = it,
                priorityOutboundTag = it,
                excludeOutboundTag = "",
                url = DEFAULT_PROBE_URL,
                timeoutMillis = 5_000,
                concurrency = 1,
                deadlineMillis = 20_000,
            )
        }
        val continuingGroup = latencyActionContext?.takeIf {
            !clearMeasurement && it.autoGroup != null && latencyContextCurrentLocked(it)
        }
        val recoveryGroup = (recoveryGroupCompletion?.action ?: recentRecoveryGroupAction)?.takeIf {
            !clearMeasurement && it.tag == selectedAutoGroup() &&
                SystemClock.elapsedRealtime() <= it.resultsThroughElapsedMillis
        }
        // An explicit group scan can choose a new leaf while it is in progress.
        // Its measurements remain valid for that group's current leaf.
        if (continuingGroup == null) {
            cancelLatencyObserversLocked(preserveRecoveryGroup = recoveryGroup != null)
            latencyTimeoutRunnable?.let(mainHandler::removeCallbacks)
            latencyTimeoutRunnable = null
            latencyActionGeneration++
            latencyActionInFlight = false
            latencyChecking = false
        }
        measurementNotBeforeSeconds = System.currentTimeMillis() / 1_000L
        val measurement = continuingGroup?.autoGroup?.measurements?.get(target)
            ?: recoveryGroup?.measurements?.get(target)
        displayedMeasurementMillis = measurement?.measuredAt ?: 0L
        latencyDeadlineExpired = false
        presentation = presentation.copy(
            latencyMillis = measurement?.delay,
            urlTestRequest = request,
        )
        persistPresentation(presentation)
        return true
    }

    internal fun updateGroupsSnapshot(
        selected: Map<String, String>,
        latencyHistory: List<Map<String, Any?>>,
        runtime: Long,
        network: Long,
        revision: Long = 0L,
    ) {
        synchronized(this) {
            if (runtime != startupRuntimeGeneration || network != startupNetworkGeneration ||
                !foregroundStarted || lifecycleStatus != "Connected" ||
                (revision > 0L && revision <= lastGroupsRevision)
            ) return
            val committed = SingboxController.committedNetworkServerTag(runtime, network)
            if (committed != null && selected["select"] != committed) return
            if (revision > 0L) lastGroupsRevision = revision
            updateSelectedOutbounds(selected, runtime, network, startProbe = false)
            if (selectedOutboundsReady && lifecycleStatus == "Connected") {
                val tag = presentation.urlTestRequest?.targetOutboundTag
                val history = latencyHistory.lastOrNull { it["tag"] == tag }
                val delay = (history?.get("delay") as? Long)?.takeIf { it > 0L }
                val status = history?.get("status")
                val seconds = history?.get("time") as? Long ?: 0L
                val time = seconds * 1_000L
                val actionStartedAt = latencyActionContext?.startedAtMillis?.takeIf { latencyActionInFlight } ?: 0L
                // A group snapshot describes the selected leaf and its history
                // together. Use it for display without completing a URLTest.
                if (status == "cleared" && tag != null) {
                    SingboxController.clearCachedNotificationLatency(tag, runtime, network, seconds)
                    if (seconds <= 0L || displayedMeasurementMillis / 1_000L <= seconds) {
                        displayedMeasurementMillis = 0L
                        if (presentation.latencyMillis != null) {
                            presentation = presentation.copy(latencyMillis = null)
                            persistPresentation(presentation)
                            refreshLocked()
                        }
                    }
                } else if ((delay != null || status == "unavailable") && seconds >= historyNotBeforeSeconds &&
                    time > maxOf(displayedMeasurementMillis, actionStartedAt)
                ) {
                    displayedMeasurementMillis = time
                    if (presentation.latencyMillis != delay) {
                        presentation = presentation.copy(latencyMillis = delay)
                        persistPresentation(presentation)
                    }
                    refreshLocked()
                }
            }
            requestStartupLatencyIfReady()
        }
    }

    fun updateSelectedOutbounds(selected: Map<String, String>, runtimeGeneration: Long? = null, networkGeneration: Long? = null, startProbe: Boolean = true) {
        synchronized(this) {
            if (!foregroundStarted || lifecycleStatus !in setOf("Connected", "Waiting for network")) return
            if (runtimeGeneration != null && runtimeGeneration != startupRuntimeGeneration) return
            if (networkGeneration != null && networkGeneration != startupNetworkGeneration) return
            val oldTarget = presentation.urlTestRequest?.targetOutboundTag.orEmpty()
            val wasReady = selectedOutboundsReady
            val previousAutoGroup = selectedAutoGroup()
            selectedOutbounds = selected.toMap()
            val autoGroup = selectedAutoGroup()
            val groupChanged = previousAutoGroup != autoGroup &&
                (latencyActionInFlight || recoveryGroupCompletion != null || recentRecoveryGroupAction != null)
            if (setPingTarget(resolveCurrentPingTarget(), clearMeasurement = groupChanged)) refreshLocked()
            if (wasReady && oldTarget != presentation.urlTestRequest?.targetOutboundTag.orEmpty()) selectionEpoch++
            selectedOutboundsReady = hasAuthoritativePingTarget()
            updateStartupContext()
            val recoveryLookup = pendingSelectionLookup as? RecoverySelectionLookup
            if ((selectedOutboundsReady || autoGroup != null) && recoveryLookup != null && !recoveryLookup.readyPosted) {
                recoveryLookup.readyPosted = true
                mainHandler.post { recoveryLookup.onReady() }
            }
            if (startProbe) onGroupsSnapshotReady()
        }
    }

    fun onRuntimeReady(runtimeGeneration: Long, networkGeneration: Long, tileStartup: Boolean) {
        synchronized(this) {
            if (lifecycleStatus != "Connected" && lifecycleStatus != "Waiting for network") return
            if (networkGeneration < startupNetworkGeneration) return
            if (runtimeGeneration != this.startupRuntimeGeneration) {
                this.startupRuntimeGeneration = runtimeGeneration
                uplinkTotal = 0L
                downlinkTotal = 0L
                trafficAvailable = false
                resetTrafficRateLocked()
                startupNetworkGeneration = networkGeneration
                pendingSelectionLookup = null
                historyNotBeforeSeconds = System.currentTimeMillis() / 1_000L
                startupMeasurementFinished = false
                selectionEpoch = 0L
                selectedOutbounds = emptyMap()
                selectedOutboundsReady = false
                setPingTarget(resolveCurrentPingTarget(), clearMeasurement = true)
            } else {
                onNetworkGenerationChanged(networkGeneration)
            }
            this.tileStartup = tileStartup
            updateStartupContext()
            requestStartupLatencyIfReady()
        }
    }

    fun onNetworkGenerationChanged(networkGeneration: Long) {
        synchronized(this) {
            if (networkGeneration <= startupNetworkGeneration) return
            startupNetworkGeneration = networkGeneration
            pendingSelectionLookup = null
            // The history stream has only whole-second timestamps.
            historyNotBeforeSeconds = System.currentTimeMillis() / 1_000L + 1L
            selectedOutbounds = emptyMap()
            selectedOutboundsReady = false
            setPingTarget(resolveCurrentPingTarget(), clearMeasurement = true)
            updateStartupContext()
            refreshLocked()
        }
    }

    private fun updateStartupContext() {
        startupOwnership.update(
            startupRuntimeGeneration, startupNetworkGeneration,
            presentation.urlTestRequest?.targetOutboundTag.orEmpty(),
            foregroundStarted && lifecycleStatus == "Connected" && selectedOutboundsReady,
            tileStartup,
            selectionEpoch,
        )
        clientStartupRequest?.takeIf {
            it.runtime == startupRuntimeGeneration && it.network == startupNetworkGeneration &&
                coversPingTarget(it.group, it.target, it.included, it.excluded)
        }?.let { it.ownershipToken = startupOwnership.clientRequest(true) }
    }

    private fun hasAuthoritativePingTarget(): Boolean {
        var tag = rootOutboundTag
        val visited = mutableSetOf<String>()
        while (tag.isNotEmpty() && visited.add(tag)) {
            val outbound = configuredOutbounds?.get(tag) ?: return false
            if (outbound.type !in setOf("selector", "urltest", "profile", "profile-balancer"))
                return outbound.type !in setOf("direct", "block", "dns", "")
            tag = selectedOutbounds[tag]?.takeIf { it in outbound.members } ?: return false
        }
        return false
    }

    private fun requestStartupLatencyIfReady() {
        if (startupMeasurementFinished || latencyActionInFlight || pendingSelectionLookup != null) return
        if (selectedOutboundsReady && lifecycleStatus == "Connected") {
            val leaf = presentation.urlTestRequest?.targetOutboundTag.orEmpty()
            SingboxController.cachedNotificationLatency(leaf, startupRuntimeGeneration, startupNetworkGeneration, selectionEpoch)?.let {
                onUrlTestResult(it.tag, it.delay, it.measuredAtMillis / 1_000L, it.status,
                    it.runtime, it.network, it.measuredAtMillis, it.revision, it.sessionId, it.error, it.selection)
            }
            if (startupMeasurementFinished) return
        }
        val token = startupOwnership.claimNative() ?: return
        nativeStartupToken = token
        if (!requestLatencyRefresh(startup = true)) {
            startupOwnership.nativeFailed(token)
        }
    }

    fun onGroupsSnapshotReady() {
        synchronized(this) {
            requestStartupLatencyIfReady()
        }
    }

    internal fun canPrepareStartupUrlTest(runtime: Long, network: Long): Boolean = synchronized(this) {
        startupRuntimeGeneration == runtime && startupNetworkGeneration == network &&
            lifecycleStatus == "Connected" && (!tileStartup || selectedOutboundsReady)
    }

    fun prepareStartupUrlTest(runtimeGeneration: Long, tags: Set<String>, callback: (Map<String?, Any?>) -> Unit) {
        synchronized(this) {
            updateStartupContext()
            val networkGeneration = startupNetworkGeneration
            val requestedTarget = presentation.urlTestRequest?.targetOutboundTag.orEmpty()
            val requestedSelection = selectionEpoch
            var reservation: Long? = null
            var delivered = false
            fun deliver(borrowed: StartupLatencyOwnership.Measurement?, pendingTag: String = "") {
                val selectedSnapshot = selectedOutbounds.toMap()
                mainHandler.post {
                    if (delivered) return@post
                    delivered = true
                    callback(mapOf(
                        "valid" to (runtimeGeneration == startupRuntimeGeneration && networkGeneration == startupNetworkGeneration &&
                            requestedTarget == presentation.urlTestRequest?.targetOutboundTag.orEmpty() && requestedSelection == selectionEpoch),
                        "runtimeGeneration" to runtimeGeneration,
                        "networkGeneration" to networkGeneration,
                        "borrowedTag" to (borrowed?.tag ?: pendingTag),
                        "startupLeaseToken" to if (borrowed == null && pendingTag.isEmpty()) (reservation ?: 0L) else 0L,
                        "delayMillis" to borrowed?.delayMillis,
                        "measuredAtMillis" to borrowed?.measuredAtMillis,
                        "status" to borrowed?.status.orEmpty(),
                        "revision" to borrowed?.revision,
                        "sessionId" to borrowed?.sessionId,
                        "error" to borrowed?.error.orEmpty(),
                        "selectedOutbounds" to selectedSnapshot,
                    ))
                }
            }
            reservation = startupOwnership.prepareClient(runtimeGeneration, tags) { deliver(it) }
            if (reservation != null) mainHandler.postDelayed({
                synchronized(this) {
                    if (startupOwnership.expireReservation(reservation)) requestStartupLatencyIfReady()
                }
            }, 5_000L)
            // A client-owned manual/full session may outlive the notification
            // probe budget. Report ownership, not a fabricated measurement.
            val waitingTag = presentation.urlTestRequest?.targetOutboundTag.orEmpty()
            mainHandler.postDelayed({ deliver(null, waitingTag.takeIf { it in tags }.orEmpty()) }, 36_000L)
        }
    }

    fun onClientUrlTestRequested(group: String, target: String, included: List<String>, excluded: String,
        deadlineMillis: Int = 20_000, requestId: String = "",
    ): Long? {
        synchronized(this) {
            if (!foregroundStarted || lifecycleStatus != "Connected" || startupRuntimeGeneration <= 0L ||
                (selectedOutboundsReady && !coversPingTarget(group, target, included, excluded))
            ) return null
            val request = ClientStartupRequest(
                ++clientRequestSequence, startupRuntimeGeneration, startupNetworkGeneration,
                group, target, included.toList(), excluded,
                startupOwnership.clientRequest(true),
                requestId,
            )
            clientStartupRequest = request
            refreshLocked()
            mainHandler.postDelayed({
                synchronized(this) {
                    if (clientStartupRequest?.id != request.id) return@synchronized
                    finishClientUrlTestLocked(request)
                }
            }, (if (deadlineMillis > 0) deadlineMillis.toLong() else 120_000L) + 1_000L)
            return request.id
        }
    }

    fun dispatchStartupUrlTest(token: Long, runtime: Long, network: Long, group: String, target: String,
        included: List<String>, excluded: String, deadlineMillis: Int, requestId: String,
    ): Long? {
        synchronized(this) {
            if (runtime != startupRuntimeGeneration || network != startupNetworkGeneration ||
                !coversPingTarget(group, target, included, excluded) || !startupOwnership.dispatchClient(token)
            ) return null
            return onClientUrlTestRequested(group, target, included, excluded, deadlineMillis, requestId)
        }
    }

    fun validateNativeStartup(token: Long, runtime: Long, network: Long, selection: Long): Boolean = synchronized(this) {
        runtime == startupRuntimeGeneration && network == startupNetworkGeneration &&
            selection == selectionEpoch && startupOwnership.dispatchNative(token)
    }

    private fun completeRecoveryGroup(requestId: String, outcome: NetworkHandoverProbeOutcome, timedOut: Boolean = false) {
        val deliver = synchronized(this) {
            val pending = recoveryGroupCompletion?.takeIf { it.requestId == requestId } ?: return
            recoveryGroupCompletion = null
            recentRecoveryGroupAction = pending.action.takeIf { it.measurements.isNotEmpty() }
            mainHandler.removeCallbacks(pending.timeout)
            if (timedOut && presentation.latencyMillis == null) latencyDeadlineExpired = true
            refreshLocked()
            pending.onComplete
        }
        deliver(outcome)
    }

    internal fun onUrlTestSessionTerminal(
        requestId: String,
        runtime: Long,
        network: Long,
        outcome: NetworkHandoverProbeOutcome = NetworkHandoverProbeOutcome.INCONCLUSIVE,
    ) {
        completeRecoveryGroup(requestId, outcome)
        synchronized(this) {
            val action = latencyActionContext
            if (action?.autoGroup != null && action.requestId == requestId &&
                action.runtime == runtime && action.network == network && latencyContextCurrentLocked(action)
            ) {
                completeLatencyAction(latencyActionGeneration)
            }
            val request = clientStartupRequest?.takeIf {
                requestId.isNotEmpty() && it.logicalSessionId == requestId && it.runtime == runtime && it.network == network
            } ?: return
            finishClientUrlTestLocked(request)
        }
    }

    private fun finishClientUrlTestLocked(request: ClientStartupRequest) {
        clientStartupRequest = null
        request.ownershipToken?.let { token ->
            // A non-force tile fallback can join a still-running core test.
            if (startupOwnership.expireClient(token)) requestStartupLatencyIfReady()
        }
        refreshLocked()
    }

    private fun coversPingTarget(group: String, target: String, included: List<String>, excluded: String): Boolean {
        val leaf = presentation.urlTestRequest?.targetOutboundTag.orEmpty()
        if (leaf.isEmpty() || excluded == leaf) return false
        if (target.isNotEmpty()) return target == leaf
        if (included.isNotEmpty()) return leaf in included
        val visited = mutableSetOf<String>()
        fun contains(tag: String): Boolean = tag == leaf ||
            (visited.add(tag) && configuredOutbounds?.get(tag)?.members.orEmpty().any(::contains))
        return contains(group)
    }

    fun onClientUrlTestDispatchFailed(token: Long) {
        synchronized(this) {
            val request = clientStartupRequest?.takeIf { it.id == token } ?: return
            clientStartupRequest = null
            request.ownershipToken?.let { if (startupOwnership.clientFailed(it)) requestStartupLatencyIfReady() }
            refreshLocked()
        }
    }

    private fun ensureChannel() {
        val channel = NotificationChannel(
            if (service is MeowProbeService) PROBE_CHANNEL_ID else CHANNEL_ID,
            if (service is MeowProbeService) "Etonify: проверка серверов" else "Etonify VPN",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = if (service is MeowProbeService) {
                "Проверка доступности прокси-серверов"
            } else {
                "VPN connection status"
            }
            setShowBadge(false)
            setSound(null, null)
        }
        notificationManager.createNotificationChannel(channel)
    }

    internal fun onNetworkServerSelectionChanged(tag: String, runtime: Long, network: Long) = synchronized(this) {
        if (runtime != startupRuntimeGeneration || network != startupNetworkGeneration) return@synchronized
        updateSelectedOutbounds(selectedOutbounds + ("select" to tag), runtime, network, startProbe = false)
        refreshLocked()
    }

    private fun refreshLocked() {
        syncLatencyDotsLocked()
        if (!foregroundStarted || refreshPending) {
            return
        }
        // Several core events can arrive in one main-loop turn. Coalescing
        // them prevents Android from seeing a burst of foreground-notification
        // reposts, which can make an ongoing VPN notification jump around the
        // shade relative to navigation and media notifications.
        val queuedGeneration = notificationGeneration
        refreshPending = true
        mainHandler.post {
            synchronized(this) {
                if (
                    foregroundRefreshCanDeliver(
                        foregroundStarted = foregroundStarted,
                        queuedGeneration = queuedGeneration,
                        currentGeneration = notificationGeneration,
                    )
                ) {
                    refreshPending = false
                    notificationManager.notify(notificationId, buildNotification())
                }
            }
        }
    }

    private fun buildNotification(): Notification {
        val connected = lifecycleStatus == "Connected"
        val showDetails = connected && presentation.detailed
        val title = if (showDetails) {
            SingboxController.networkServerLabel() ?: presentation.title.ifEmpty { "Etonify" }
        } else {
            "Etonify"
        }
        val content = when {
            !connected -> lifecycleStatusText(lifecycleStatus)
            !showDetails -> presentation.connectedText
            else -> detailedContent()
        }
        lastRenderedTrafficText = content.takeIf { showDetails }
        val channelId = if (service is MeowProbeService) PROBE_CHANNEL_ID else CHANNEL_ID
        val builder = Notification.Builder(service, channelId)
            .setContentTitle(title)
            .setContentText(content)
            .setSmallIcon(R.drawable.ic_meow_status)
            .setCategory(Notification.CATEGORY_SERVICE)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setContentIntent(contentIntent())

        if (showDetails) {
            // OEM notification layouts often collapse line breaks in
            // setContentText(). BigTextStyle preserves the dedicated totals
            // line when both current speed and total traffic are shown.
            builder.setStyle(Notification.BigTextStyle().bigText(content))
        }

        if (
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            foregroundPresentationNeedsImmediateDelivery(lifecycleStatus)
        ) {
            // IMMEDIATE is needed only while a new foreground service is
            // becoming visible. Reapplying it to the long-running Connected
            // notification asks Android to promote every traffic refresh.
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        if (showDetails && presentation.urlTestRequest != null &&
            (selectedAutoGroup() != null || resolveCurrentPingTarget(allowFallback = true).isNotEmpty())
        ) {
            builder.addAction(
                Notification.Action.Builder(
                    Icon.createWithResource(service, android.R.drawable.ic_popup_sync),
                    presentation.refreshLabel,
                    notificationActionIntent(
                        MeowNotificationActionReceiver.ACTION_REFRESH_LATENCY,
                        ACTION_REFRESH_REQUEST_CODE,
                    ),
                ).build(),
            )
        }
        builder.addAction(
            Notification.Action.Builder(
                Icon.createWithResource(service, android.R.drawable.ic_menu_close_clear_cancel),
                presentation.stopLabel,
                // A receiver can stop an existing service without creating a
                // new one when Android delivers a stale notification action.
                notificationActionIntent(
                    MeowNotificationActionReceiver.ACTION_STOP_RUNTIME,
                    ACTION_STOP_REQUEST_CODE,
                ),
            ).build(),
        )
        return builder.build()
    }

    private fun detailedContent(): String {
        val speed = "↓ ${formatRate(displayedDownlink)}  ↑ ${formatRate(displayedUplink)}"
        val totals = "↓ ${formatBytes(downlinkTotal)}  ↑ ${formatBytes(uplinkTotal)}"
        val latency = when {
            isNativeLatencyCheckingLocked() -> latencyCheckingTextLocked()
            presentation.latencyMillis != null -> "${presentation.latencyMillis} мс"
            isClientLatencyCheckingLocked() -> latencyCheckingTextLocked()
            displayedMeasurementMillis > 0L || latencyDeadlineExpired -> presentation.unavailableText
            else -> "—"
        }
        return notificationDetailedContent(
            trafficDisplayMode = presentation.trafficDisplayMode,
            speed = speed,
            totals = totals,
            totalLabel = presentation.totalLabel,
            latency = latency,
        )
    }

    private fun isNativeLatencyCheckingLocked(): Boolean =
        (latencyChecking && latencyActionContext?.let {
            it.autoGroup == null || displayedMeasurementMillis < it.startedAtMillis || presentation.latencyMillis == null
        } != false) || pendingSelectionLookup != null ||
            (recoveryGroupCompletion != null && presentation.latencyMillis == null)

    private fun isClientLatencyCheckingLocked(): Boolean = clientStartupRequest?.let {
        it.runtime == startupRuntimeGeneration && it.network == startupNetworkGeneration &&
            coversPingTarget(it.group, it.target, it.included, it.excluded)
    } == true

    private fun latencyCheckingTextLocked(): String =
        presentation.checkingText.trimEnd('.', '…') + ".".repeat(latencyDots)

    private fun canAnimateLatencyDotsLocked(): Boolean = trafficVisibleLocked() &&
        (isNativeLatencyCheckingLocked() || (presentation.latencyMillis == null && isClientLatencyCheckingLocked()))

    private fun syncLatencyDotsLocked() {
        if (!canAnimateLatencyDotsLocked()) {
            if (latencyDotsQueued) mainHandler.removeCallbacks(advanceLatencyDots)
            latencyDotsQueued = false
            latencyDots = 1
        } else if (!latencyDotsQueued) {
            latencyDotsQueued = true
            mainHandler.postDelayed(advanceLatencyDots, LATENCY_DOT_INTERVAL_MS)
        }
    }

    private fun lifecycleStatusText(status: String): String = when (status) {
        "Starting" -> "Подключение…"
        "Restarting" -> "Перезапуск…"
        "Reloading" -> "Применение настроек…"
        "Waiting for network" -> "Ожидание сети…"
        "Stopping" -> "Отключение…"
        else -> status
    }

    private fun notificationActionIntent(action: String, requestCode: Int): PendingIntent =
        MeowNotificationActionReceiver.pendingIntent(service, action, requestCode)

    private fun contentIntent(): PendingIntent {
        val intent = Intent(service, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        return PendingIntent.getActivity(
            service,
            CONTENT_REQUEST_CODE,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun formatBytes(bytes: Long): String {
        if (bytes <= 0L) return "0 Б"
        val units = arrayOf("Б", "КБ", "МБ", "ГБ", "ТБ")
        var value = bytes.toDouble()
        var index = 0
        while (value >= 1024.0 && index < units.lastIndex) {
            value /= 1024.0
            index++
        }
        val precision = when {
            value >= 100.0 || index == 0 -> 0
            value >= 10.0 -> 1
            else -> 2
        }
        return "%.${precision}f%s".format(java.util.Locale.US, value, units[index])
    }

    private fun formatRate(bytesPerSecond: Long): String =
        "${formatBytes(max(0L, bytesPerSecond))}/с"
}

/**
 * A foreground service needs immediate notification delivery only while it is
 * being created. Once connected, leave ordering and visual timing to Android
 * so Etonify's regular traffic refreshes do not compete with navigation or
 * media notifications.
 */
internal fun foregroundPresentationNeedsImmediateDelivery(status: String): Boolean =
    status == "Starting" || status == "Restarting"

internal fun foregroundRefreshCanDeliver(
    foregroundStarted: Boolean,
    queuedGeneration: Long,
    currentGeneration: Long,
): Boolean = foregroundStarted && queuedGeneration == currentGeneration

internal fun notificationDetailedContent(
    trafficDisplayMode: String,
    speed: String,
    totals: String,
    totalLabel: String,
    latency: String,
): String = when (trafficDisplayMode) {
    notificationTrafficModeTotal -> "$totalLabel: $totals  ·  $latency"
    notificationTrafficModeBoth -> "$speed  ·  $latency\n$totalLabel: $totals"
    else -> "$speed  ·  $latency"
}
