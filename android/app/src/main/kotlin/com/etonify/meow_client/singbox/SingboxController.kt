package com.etonify.meow_client.singbox

import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import com.etonify.meow_client.MeowApplication
import com.etonify.meow_client.MeowQuickSettingsTileService
import com.etonify.meow_client.generated.runtimeEventClearLogs
import com.etonify.meow_client.generated.runtimeEventClient
import com.etonify.meow_client.generated.runtimeEventGroups
import com.etonify.meow_client.generated.runtimeEventLogLevel
import com.etonify.meow_client.generated.runtimeEventLogs
import com.etonify.meow_client.generated.runtimeEventNativeLog
import com.etonify.meow_client.generated.runtimeEventNetwork
import com.etonify.meow_client.generated.runtimeEventState
import com.etonify.meow_client.generated.runtimeEventStatus
import com.etonify.meow_client.generated.runtimeEventUrlTest
import io.flutter.plugin.common.EventChannel
import io.nekohasekai.libbox.CommandClient
import io.nekohasekai.libbox.CommandClientHandler
import io.nekohasekai.libbox.CommandClientOptions
import io.nekohasekai.libbox.Libbox
import io.nekohasekai.libbox.LogEntry
import io.nekohasekai.libbox.LogIterator
import io.nekohasekai.libbox.OutboundGroupIterator
import io.nekohasekai.libbox.OutboundGroupItemIterator
import io.nekohasekai.libbox.StatusMessage
import io.nekohasekai.libbox.StringIterator
import io.nekohasekai.libbox.URLTestUpdate
import org.json.JSONObject
import java.util.ArrayDeque
import java.util.concurrent.CountDownLatch
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference

object SingboxController {
    private const val TAG = "MeowSingbox"
    private const val STATUS_EVENT_THROTTLE_MS = 1_000L
    // New cores opt into slower status sampling while idle. Older cores
    // interpret a negative interval as the default one-second interval.
    private const val ADAPTIVE_STATUS_INTERVAL = -1L
    private const val GROUPS_EVENT_THROTTLE_COOL_MS = 1_500L
    private const val GROUPS_EVENT_THROTTLE_TEST_MS = 250L
    @Volatile private var interactiveUrlTestUntilMs = 0L
    private const val GROUPS_DIAGNOSTIC_LOG_THROTTLE_MS = 2_000L
    private val mainHandler = Handler(Looper.getMainLooper())
    // Standalone clients still control one daemon/runtime. Keep command RPCs
    // on one lane: concurrent URLTest and selector clients can otherwise see
    // different runtime state and interfere with the active outbound.
    private val commandLanes = CommandExecutionLanes()
    private val commandExecutor = commandLanes.commands
    private val lookupExecutor = ThreadPoolExecutor(
        4,
        4,
        30L,
        TimeUnit.SECONDS,
        java.util.concurrent.ArrayBlockingQueue(64),
        { runnable -> Thread(runnable, "MeowLookup").apply { isDaemon = true } },
        ThreadPoolExecutor.AbortPolicy(),
    ).apply {
        allowCoreThreadTimeOut(true)
    }
    private val lookupTasks = CallbackTaskExecutor(
        worker = lookupExecutor,
        callbackExecutor = java.util.concurrent.Executor { runnable -> mainHandler.post(runnable) },
    )
    private val statusEvents = LatestStatusEventQueue<Map<String, Any?>>()
    private val groupsEventScheduled = AtomicBoolean(false)
    private val runtimeGeneration = AtomicLong(0)
    private val runtimeStartGeneration = AtomicLong(0)
    private val externalStopGeneration = AtomicLong(0)
    private val stateRevision = AtomicLong(0)
    private data class NetworkSelection(val runtime: Long, val network: Long, val choice: NetworkServerChoice)
    @Volatile private var networkSelection: NetworkSelection? = null
    private val latestNetworkEvent = AtomicReference<Map<String, Any?>?>()
    internal fun networkServerLabel(): String? = networkSelection
        ?.takeIf { running && it.runtime == activeRuntimeGeneration }
        ?.choice?.let { it.label ?: it.tag }
    internal fun networkTileLabel(): String? = networkSelection
        ?.takeIf { running && it.runtime == activeRuntimeGeneration }
        ?.choice?.let { if (it.tag == "lowest") "Auto" else it.tileLabel ?: it.label ?: it.tag }
    internal fun committedNetworkServerTag(runtime: Long, network: Long): String? =
        networkSelection?.takeIf { it.runtime == runtime && it.network == network }?.choice?.tag
    val externalStopRevision: Long get() = externalStopGeneration.get()
    val runtimeStateRevision: Long get() = stateRevision.get()

    @Synchronized
    fun runtimeStateSnapshot(
        runtimeIntentFresh: Boolean = MeowApplication.isRuntimeIntentFresh(),
    ): Map<String, Any?> = mapOf(
        "running" to running,
        "mode" to serviceMode,
        "runtimeGeneration" to activeRuntimeGeneration,
        "externalStopRevision" to externalStopRevision,
        "runtimeStateRevision" to runtimeStateRevision,
        "runtimeIntentFresh" to runtimeIntentFresh,
        "networkServerSelection" to networkSelection
            ?.takeIf { running && it.runtime == activeRuntimeGeneration }
            ?.let { mapOf("profileId" to it.choice.profileId, "tag" to it.choice.tag, "networkGeneration" to it.network) },
    )

    // status() runs on a worker. Read the state and the entire sample under
    // writeStatus's lock. A service can publish its new generation just before
    // setRunning clears the previous sample, so check the captured ID too.
    @Synchronized
    internal fun runtimeStatusSnapshot(runtimeIntentFresh: Boolean): Map<String, Any?> {
        val state = runtimeStateSnapshot(runtimeIntentFresh)
        val current = running && statusRuntimeGeneration > 0L &&
            state["runtimeGeneration"] == statusRuntimeGeneration
        return state + mapOf(
            "uplink" to if (current) uplink else 0L,
            "downlink" to if (current) downlink else 0L,
            "uplinkTotal" to if (current) uplinkTotal else 0L,
            "downlinkTotal" to if (current) downlinkTotal else 0L,
            "trafficAvailable" to (current && trafficAvailable),
            "coreMemoryBytes" to if (current) coreMemoryBytes else 0L,
            "coreGoroutines" to if (current) coreGoroutines else 0,
            "connectionsIn" to if (current) connectionsIn else 0,
            "connectionsOut" to if (current) connectionsOut else 0,
        )
    }

    @Synchronized
    internal fun commitVpnSelection(runtime: Long, action: () -> Unit): Boolean {
        if (!running || runtime != activeRuntimeGeneration ||
            !MeowApplication.isRuntimeIntentFresh(RuntimeServiceModeResolver.VPN)
        ) return false
        action()
        return true
    }

    @Synchronized
    internal fun publishNetworkServerSelection(
        runtime: Long,
        choice: NetworkServerChoice?,
        network: Long = currentNetworkGeneration,
    ) {
        if (!running || runtime != activeRuntimeGeneration ||
            network != currentNetworkGeneration ||
            !MeowApplication.isRuntimeIntentFresh(RuntimeServiceModeResolver.VPN)
        ) return
        val selection = choice?.let { NetworkSelection(runtime, network, it) }
        if (networkSelection == selection) return
        networkSelection = selection
        stateRevision.incrementAndGet()
        emitCurrentState()
    }

    @Synchronized
    fun recordExternalStop(reason: String): Long {
        externalStopGeneration.incrementAndGet()
        stateRevision.incrementAndGet()
        val stopToken = cancelStartTokens(reason)
        MeowApplication.clearRuntimeIntent()
        emitCurrentState()
        return stopToken
    }

    @Synchronized
    fun runIfStoppedForStartToken(token: Long, cleanup: () -> Unit): Boolean {
        if (!isStartTokenCurrent(token) || running || MeowApplication.readRuntimeIntent() != null) {
            return false
        }
        cleanup()
        return true
    }

    @Synchronized
    fun writeIntentForStartToken(token: Long, mode: String, reason: String): Boolean {
        if (!isStartTokenCurrent(token)) return false
        MeowApplication.writeRuntimeIntent(mode, reason)
        return true
    }
    private val networkGeneration = AtomicLong(0)
    val currentNetworkGeneration: Long get() = networkGeneration.get()
    private val urlTestAttribution = NativeUrlTestAttribution()
    private val urlTestRequestSequence = AtomicLong()
    private val notificationLatencyCache = java.util.concurrent.ConcurrentHashMap<String, NativeLatencyResult>()
    internal fun cachedNotificationLatency(tag: String, runtime: Long, network: Long, selection: Long): NativeLatencyResult? =
        notificationLatencyCache[tag]?.takeIf { it.runtime == runtime && it.network == network && it.selection == selection }

    internal fun clearCachedNotificationLatency(tag: String, runtime: Long, network: Long, throughSeconds: Long) {
        val result = notificationLatencyCache[tag] ?: return
        if (result.runtime == runtime && result.network == network &&
            (throughSeconds <= 0L || result.measuredAtMillis / 1_000L <= throughSeconds)
        ) {
            notificationLatencyCache.remove(tag, result)
        }
    }
    private val stopWaiterLock = Any()
    private val stopWaiters = mutableListOf<(Boolean) -> Unit>()

    private val eventSinkRegistry = RuntimeEventSinkRegistry<EventChannel.EventSink>()
    private val eventSink: EventChannel.EventSink?
        get() = eventSinkRegistry.current()
    @Volatile
    private var uiForeground = true
    internal fun hasVisibleFlutterUi(): Boolean = uiForeground && eventSink != null

    @Volatile
    private var statusRuntimeGeneration = 0L
    private data class GroupsSnapshot(
        val revision: Long,
        val runtime: Long,
        val network: Long,
        val compact: Boolean,
        val incrementalStream: Boolean,
        val incremental: Boolean,
        val groups: List<Map<String, Any?>>,
        val latencyHistory: List<Map<String, Any?>>,
    ) {
        val payload: Map<String, Any?> = mapOf(
            "type" to runtimeEventGroups,
            "groups" to groups,
            "runtimeGeneration" to runtime,
            "networkGeneration" to network,
            "incremental" to incremental,
        )
    }
    private val groupsRevision = AtomicLong()
    private val latestGroupsSnapshot = AtomicReference<GroupsSnapshot?>()
    private val groupSnapshotModeLock = Any()
    private val setCompactGroupSnapshots by lazy {
        runCatching {
            CommandClient::class.java.getMethod("setCompactGroupSnapshots", Boolean::class.javaPrimitiveType)
        }.getOrNull()
    }
    private val isCompactGroupSnapshot by lazy {
        runCatching { OutboundGroupIterator::class.java.getMethod("compact") }.getOrNull()
    }
    private val isIncrementalGroupStream by lazy {
        runCatching { OutboundGroupIterator::class.java.getMethod("incrementalStream") }.getOrNull()
    }
    private val isIncrementalGroupSnapshot by lazy {
        runCatching { OutboundGroupIterator::class.java.getMethod("incremental") }.getOrNull()
    }
    private val refreshGroupSnapshots by lazy {
        runCatching { CommandClient::class.java.getMethod("refreshGroupSnapshots") }.getOrNull()
    }
    @Volatile
    private var lastEmittedGroupsPayload: Map<String, Any?>? = null
    private var lastStatusEventUptimeMs: Long = 0
    private var lastGroupsEventUptimeMs: Long = 0
    private var lastGroupsDiagnosticLogUptimeMs: Long = 0

    @Volatile
    var running: Boolean = false
        private set

    @Volatile
    var serviceMode: String = ""
        private set

    @Volatile
    var activeRuntimeGeneration: Long = 0
        private set

    @Volatile
    var uplink: Long = 0
        private set

    @Volatile
    var downlink: Long = 0
        private set

    @Volatile
    var uplinkTotal: Long = 0
        private set

    @Volatile
    var downlinkTotal: Long = 0
        private set

    /**
     * Latest lightweight runtime counters from the libbox status stream.
     * They are diagnostic data only: no polling is added on the Android side.
     */
    @Volatile
    var coreMemoryBytes: Long = 0
        private set

    @Volatile
    var coreGoroutines: Int = 0
        private set

    @Volatile
    var connectionsIn: Int = 0
        private set

    @Volatile
    var connectionsOut: Int = 0
        private set

    @Volatile
    private var trafficAvailable: Boolean = false

    @Volatile
    private var commandClient: CommandClient? = null
    private val commandClientLifecycle = CommandClientLifecycle()
    private val commandReconnectLock = Any()
    private var commandReconnectRunnable: Runnable? = null

    private fun createCommandClientHandler(epoch: Long) = object : CommandClientHandler {
        private val groupResults = GroupResultCache()
        private val logReplay = RuntimeLogReplayTracker()
        override fun connected() {
            handleCommandClientConnected(epoch)
        }

        override fun disconnected(message: String?) {
            handleCommandClientDisconnected(epoch, message)
        }

        override fun clearLogs() {
            if (!commandClientLifecycle.acceptsEvents(epoch)) return
            logReplay.onClearLogs()
            captureLogDelivery(epoch)?.let { emitCommandLog(it, mapOf("type" to runtimeEventClearLogs)) }
        }

        override fun initializeClashMode(modeList: StringIterator?, currentMode: String?) = Unit

        override fun setDefaultLogLevel(level: Int) {
            if (!commandClientLifecycle.acceptsEvents(epoch)) return
            captureLogDelivery(epoch)?.let { emitCommandLog(it, mapOf("type" to runtimeEventLogLevel, "level" to level)) }
        }

        override fun updateClashMode(newMode: String?) = Unit

        override fun writeConnectionEvents(events: io.nekohasekai.libbox.ConnectionEvents?) = Unit

        override fun writeGroups(message: OutboundGroupIterator?) {
            if (message == null || !commandClientLifecycle.acceptsEvents(epoch)) return
            val now = SystemClock.uptimeMillis()
            val compact = runCatching { isCompactGroupSnapshot?.invoke(message) == true }.getOrDefault(false)
            val incrementalStream = isIncrementalGroupStream?.invoke(message) == true
            val incremental = isIncrementalGroupSnapshot?.invoke(message) == true
            val collectDiagnostics = now - lastGroupsDiagnosticLogUptimeMs >= GROUPS_DIAGNOSTIC_LOG_THROTTLE_MS
            // Capture before iterating: large provider groups can take long
            // enough for a handover to happen while this snapshot is encoded.
            val eventNetworkGeneration = networkGeneration.get()
            val eventRuntimeGeneration = activeRuntimeGeneration
            val eventGroupsRevision = groupsRevision.incrementAndGet()
            val groups = mutableListOf<Map<String, Any?>>()
            val notificationResults = mutableListOf<Map<String, Any?>>()
            val selectedGroups = mutableListOf<String>()
            var itemCount = 0
            val uniqueItemTags = mutableSetOf<String>()
            val resultLocations = HashMap<String, Pair<MutableList<Map<String, Any?>>, Int>>()
            var availableCount = 0
            var unavailableCount = 0
            var maxDelay = 0L
            var maxDelayTag = ""
            while (message.hasNext()) {
                val group = message.next()
                val selected = group.selected
                if (collectDiagnostics && selectedGroups.size < 6 && !selected.isNullOrBlank()) {
                    selectedGroups += "${group.tag}=$selected"
                }
                val items = mutableListOf<Map<String, Any?>>()
                val iterator = group.items
                while (iterator.hasNext()) {
                    val item = iterator.next()
                    // A concrete outbound can belong to several provider and
                    // synthetic groups. Its history is global by tag; send it
                    // once while retaining every group's selection metadata.
                    val itemTag = item.tag
                    if (itemTag.isNullOrBlank()) {
                        continue
                    }
                    val delay = item.urlTestDelay
                    val time = item.urlTestTime
                    val status = item.urlTestStatus
                    val error = item.urlTestError
                    val errorCode = item.urlTestErrorCode
                    if (delay <= 0L &&
                        time <= 0L &&
                        status.isNullOrBlank() &&
                        error.isNullOrBlank() &&
                        errorCode.isNullOrBlank()
                    ) {
                        continue
                    }
                    val location = resultLocations[itemTag]
                    if (location != null &&
                        (location.first[location.second]["time"] as Long) >= time
                    ) continue
                    itemCount++
                    uniqueItemTags.add(itemTag)
                    if (delay > 0L) {
                        availableCount++
                        if (delay > maxDelay) {
                            maxDelay = delay.toLong()
                            maxDelayTag = item.tag.orEmpty()
                        }
                    }
                    if ((status ?: "").equals("unavailable", ignoreCase = true)) {
                        unavailableCount++
                    }
                    val result = groupResults.result(
                        itemTag, item.type, delay.toLong(), time,
                        status, error, errorCode,
                    )
                    if (location == null) {
                        resultLocations[itemTag] = items to items.size
                        items += result
                    } else {
                        location.first[location.second] = result
                    }
                    // A notification action can outlive Flutter's event sink.
                    // Feed its targeted URLTest from the same native stream that
                    // backs the proxy list, never from a synthetic TCP probe.
                    notificationResults += result
                }
                groups += mapOf(
                    "tag" to group.tag,
                    "type" to group.type,
                    "selectable" to group.selectable,
                    "selected" to group.selected,
                    "expanded" to group.isExpand,
                    // The proxy UI owns its presentation order. Sorting every
                    // native snapshot duplicates work and allocates another
                    // full list for large provider groups.
                    "items" to items,
                )
            }
            if (!incremental) groupResults.retain(uniqueItemTags)
            if (itemCount > 0 && collectDiagnostics) {
                lastGroupsDiagnosticLogUptimeMs = now
                val summary =
                    "urltest_groups_event groups=${groups.size} memberships=$itemCount " +
                        "uniqueTags=${uniqueItemTags.size} " +
                        "available=$availableCount unavailable=$unavailableCount " +
                        "maxDelayMs=$maxDelay maxDelayTag=$maxDelayTag " +
                        "selected=${selectedGroups.joinToString(",")}"
                MeowDiagnostics.log(TAG, summary)
                if (maxDelay >= 1000L) {
                    log("warning", "urltest_high_delay $summary")
                }
            }
            if (!commandClientLifecycle.acceptsEvents(epoch) || eventRuntimeGeneration != activeRuntimeGeneration ||
                eventNetworkGeneration != networkGeneration.get()
            ) return
            emitCoalescedGroups(
                GroupsSnapshot(
                    eventGroupsRevision, eventRuntimeGeneration, eventNetworkGeneration,
                    compact, incrementalStream, incremental, groups, notificationResults,
                ),
            )
        }

        override fun writeURLTestUpdate(message: URLTestUpdate?) {
            if (message == null || !commandClientLifecycle.acceptsEvents(epoch)) return
            val payload = mutableMapOf<String, Any?>(
                "type" to runtimeEventUrlTest,
                "runtimeGeneration" to activeRuntimeGeneration,
            )
            message.result?.let { result ->
                val context = urlTestAttribution.result(result.sessionID, result.logicalSessionID.orEmpty())
                val eventNetworkGeneration = context?.network ?: 0L
                payload["result"] = mapOf(
                    "tag" to result.tag,
                    "measuredAtMillis" to result.measuredAtMillis,
                    "delay" to result.delay,
                    "status" to result.status,
                    "error" to result.error,
                    "errorCode" to result.errorCode,
                    "revision" to result.revision,
                    "networkGeneration" to eventNetworkGeneration,
                    "coreNetworkGeneration" to result.networkGeneration,
                    "sessionId" to result.sessionID,
                    "logicalSessionId" to result.logicalSessionID,
                    "physicalNetworkEpoch" to result.physicalNetworkEpoch,
                )
                if (context != null) {
                    val nativeResult = NativeLatencyResult(context.runtime, context.network, result.tag.orEmpty(),
                        result.delay.toLong(), result.measuredAtMillis, result.status.orEmpty(), result.revision,
                        result.sessionID, result.error.orEmpty(), context.selection)
                    if (context.runtime == activeRuntimeGeneration && context.network == networkGeneration.get() &&
                        context.selection == MeowBoxService.notificationSelectionEpoch(context.runtime))
                        notificationLatencyCache[nativeResult.tag] = nativeResult
                    MeowBoxService.publishNotificationUrlTestResult(
                    tag = result.tag,
                    delayMillis = result.delay.toLong(),
                    timeSeconds = result.measuredAtMillis / 1_000L,
                    status = result.status,
                    runtimeGeneration = context.runtime,
                    networkGeneration = context.network,
                    measuredAtMillis = result.measuredAtMillis,
                    revision = result.revision,
                    sessionId = result.sessionID,
                    error = result.error.orEmpty(),
                    selectionEpoch = context.selection,
                    logicalSessionId = result.logicalSessionID.orEmpty(),
                )
                }
            }
            message.session?.let { session ->
                val context = if (session.state == "running")
                    urlTestAttribution.running(session.sessionID, session.logicalSessionID.orEmpty()) else
                    urlTestAttribution.result(session.sessionID, session.logicalSessionID.orEmpty())
                val eventNetworkGeneration = context?.network ?: 0L
                payload["session"] = mapOf(
                    "sessionId" to session.sessionID,
                    "groupTag" to session.outboundTag,
                    "targetTag" to session.targetOutboundTag,
                    "mode" to session.mode,
                    "state" to session.state,
                    "terminalReason" to session.terminalReason,
                    "total" to session.total,
                    "completed" to session.completed,
                    "available" to session.available,
                    "unavailable" to session.unavailable,
                    "networkGeneration" to eventNetworkGeneration,
                    "coreNetworkGeneration" to session.networkGeneration,
                    "logicalSessionId" to session.logicalSessionID,
                    "physicalNetworkEpoch" to session.physicalNetworkEpoch,
                )
                if (session.state == "completed" || session.state == "cancelled") {
                    val outcome = when {
                        session.state != "completed" -> NetworkHandoverProbeOutcome.INCONCLUSIVE
                        session.available > 0 -> NetworkHandoverProbeOutcome.HEALTHY
                        session.total > 0 && session.unavailable == session.total -> NetworkHandoverProbeOutcome.UNHEALTHY
                        else -> NetworkHandoverProbeOutcome.INCONCLUSIVE
                    }
                    if (context != null) MeowBoxService.onUrlTestSessionTerminal(
                        session.logicalSessionID.orEmpty(), context.runtime, context.network, outcome,
                    )
                }
            }
            if (payload.size > 2) emit(payload)
        }

        override fun writeOutbounds(message: OutboundGroupItemIterator?) = Unit

        override fun writeLogs(messageList: LogIterator?) {
            if (!commandClientLifecycle.acceptsEvents(epoch)) return
            // Consume even when empty, filtered or detached. The initial
            // reset's provenance must never leak to the next live batch.
            val historicalReplay = logReplay.consumeBatch()
            if (messageList == null) return
            val delivery = captureLogDelivery(epoch)
            val hasSink = delivery != null
            val isVisible = hasSink && uiForeground
            var logs: MutableList<Map<String, Any?>>? = null
            while (messageList.hasNext()) {
                val entry: LogEntry = messageList.next()
                val important = entry.level <= 3
                if (!important && !hasSink) continue
                val message = entry.message.orEmpty()
                if (important) {
                    MeowDiagnostics.log(TAG, "libbox log level=${entry.level} message=$message")
                }
                if (hasSink && (isVisible || important || isRuntimeRecoveryLog(message))) {
                    if (logs == null) logs = mutableListOf()
                    logs.add(mapOf("level" to entry.level, "message" to message))
                }
            }
            if (logs != null && delivery != null) {
                emitCommandLog(
                    delivery,
                    mapOf("type" to runtimeEventLogs, "logs" to logs, "historicalReplay" to historicalReplay),
                    journalStale = true,
                )
            }
        }

        override fun writeStatus(message: StatusMessage?) {
            if (message == null || !commandClientLifecycle.acceptsEvents(epoch)) return
            val lease = statusEvents.generation()
            val generation = statusRuntimeGeneration
            val sampleUplink = message.uplink
            val sampleDownlink = message.downlink
            val sampleUplinkTotal = message.uplinkTotal
            val sampleDownlinkTotal = message.downlinkTotal
            val sampleMemory = message.memory
            val sampleGoroutines = message.goroutines
            val sampleConnectionsIn = message.connectionsIn
            val sampleConnectionsOut = message.connectionsOut
            // Some libbox builds briefly report trafficAvailable=false while
            // their cumulative counters are already populated. Treat a
            // non-zero rate or total as authoritative so the foreground
            // notification never regresses to an empty traffic state.
            val available = message.trafficAvailable ||
                sampleUplink > 0L || sampleDownlink > 0L ||
                sampleUplinkTotal > 0L || sampleDownlinkTotal > 0L
            synchronized(SingboxController) {
                if (!running || generation <= 0L || generation != activeRuntimeGeneration ||
                    generation != statusRuntimeGeneration ||
                    !commandClientLifecycle.acceptsEvents(epoch)
                ) return
                uplink = sampleUplink
                downlink = sampleDownlink
                uplinkTotal = sampleUplinkTotal
                downlinkTotal = sampleDownlinkTotal
                coreMemoryBytes = sampleMemory
                coreGoroutines = sampleGoroutines
                connectionsIn = sampleConnectionsIn
                connectionsOut = sampleConnectionsOut
                trafficAvailable = available
            }
            if (!running || generation != activeRuntimeGeneration || generation != statusRuntimeGeneration) return
            MeowBoxService.publishNotificationTraffic(
                runtimeGeneration = generation,
                uplink = sampleUplink,
                downlink = sampleDownlink,
                uplinkTotal = sampleUplinkTotal,
                downlinkTotal = sampleDownlinkTotal,
                trafficAvailable = available,
            )
            if (!hasVisibleFlutterUi()) return
            emitCoalescedStatus(
                lease,
                mapOf(
                    "type" to runtimeEventStatus,
                    "runtimeGeneration" to generation,
                    "uplink" to sampleUplink,
                    "downlink" to sampleDownlink,
                    "uplinkTotal" to sampleUplinkTotal,
                    "downlinkTotal" to sampleDownlinkTotal,
                    "coreMemoryBytes" to sampleMemory,
                    "coreGoroutines" to sampleGoroutines,
                    "connectionsIn" to sampleConnectionsIn,
                    "connectionsOut" to sampleConnectionsOut,
                    "trafficAvailable" to available,
                ),
            )
        }
    }

    fun registerEventSink(sink: EventChannel.EventSink): Long {
        val registration = eventSinkRegistry.register(sink)
        statusEvents.invalidate()
        mainHandler.post {
            if (eventSinkRegistry.canControl(registration)) {
                lastEmittedGroupsPayload = null
            }
        }
        // A fresh Flutter subscription is authoritative evidence that a UI
        // engine has been attached. The previous engine may have left this
        // flag false when its task was removed.
        uiForeground = true
        syncGroupSnapshotMode(refresh = true)
        MeowBoxService.syncStatusSamplingForAll()
        MeowDiagnostics.log(
            TAG,
            "runtime event sink attached registration=$registration running=$running",
        )
        if (running) emitCurrentNetwork()
        emitCurrentState()
        emitCurrentStatus(includeRates = false)
        emitCurrentGroups()
        if (running) {
            // Always enqueue reconciliation. CommandClientLifecycle suppresses
            // duplicates, while a queued disconnect from the old engine is
            // followed by this connect request instead of leaving diagnostics
            // permanently detached.
            connectClient()
        }
        return registration
    }

    fun clearEventSink(registration: Long) {
        if (!eventSinkRegistry.clear(registration)) {
            MeowDiagnostics.log(
                TAG,
                "runtime event sink detach ignored stale registration=$registration",
            )
            return
        }
        MeowDiagnostics.log(TAG, "runtime event sink detached registration=$registration")
        statusEvents.invalidate()
        syncGroupSnapshotMode()
        MeowBoxService.syncStatusSamplingForAll()
        // The command stream is also the source of native foreground-service
        // telemetry and latency results for notification actions.
        if (running) {
            connectClient()
        } else {
            disconnectClient()
        }
    }

    @Synchronized
    internal fun confirmedRuntimeMode(): String? = serviceMode.takeIf { running && it.isNotEmpty() }

    fun setRunning(
        value: Boolean,
        mode: String = serviceMode,
        error: String? = null,
        eventRuntimeGeneration: Long? = null,
    ) {
        val (snapshot, modeChanged) = synchronized(this) {
            val previousMode = serviceMode
            val nextStatusGeneration = if (value) activeRuntimeGeneration else 0L
            statusEvents.invalidate()
            if (!value || nextStatusGeneration != statusRuntimeGeneration) {
                uplink = 0
                downlink = 0
                uplinkTotal = 0
                downlinkTotal = 0
                coreMemoryBytes = 0
                coreGoroutines = 0
                connectionsIn = 0
                connectionsOut = 0
                trafficAvailable = false
            }
            statusRuntimeGeneration = nextStatusGeneration
            stateRevision.incrementAndGet()
            running = value
            serviceMode = if (value) mode else ""
            runtimeStateSnapshot() to (previousMode != serviceMode)
        }
        MeowDiagnostics.log(TAG, "setRunning value=$value mode=$serviceMode error=$error")
        emitCurrentState(error, eventRuntimeGeneration, snapshot)
        if (modeChanged) {
            MeowQuickSettingsTileService.requestRefresh(MeowApplication.application)
        }
        emitCurrentStatus()
        if (value) {
            // Keep the native stream alive with the foreground VPN service.
            // Flutter may be paused or completely detached in the background.
            connectClient()
        } else {
            disconnectClient()
        }
    }

    fun setUiForeground(value: Boolean, registration: Long = 0L) {
        if (!eventSinkRegistry.canControl(registration)) {
            MeowDiagnostics.log(
                TAG,
                "ui foreground ignored stale registration=$registration value=$value",
            )
            return
        }
        val changed = uiForeground != value
        if (changed) statusEvents.invalidate()
        uiForeground = value
        syncGroupSnapshotMode()
        MeowBoxService.syncStatusSamplingForAll()
        MeowDiagnostics.log(
            TAG,
            "ui foreground=$value changed=$changed registration=$registration running=$running",
        )
        if (running && hasVisibleFlutterUi()) {
            emitCurrentNetwork()
            emitCurrentState()
            emitCurrentStatus(includeRates = !changed)
            emitCurrentGroups()
        }
        if (running) {
            connectClient()
        }
    }

    internal fun markServiceStarted(
        mode: String,
        exclusionEligibleTags: Set<String>?,
        initialNetworkChoice: NetworkServerChoice? = null,
        initialSelectionNetwork: Long? = null,
    ): Long {
        val generation = runtimeGeneration.incrementAndGet()
        urlTestAttribution.clear()
        notificationLatencyCache.clear()
        runtimeExclusionTags.set(generation to exclusionEligibleTags)
        activeRuntimeGeneration = generation
        networkSelection = initialNetworkChoice?.let {
            NetworkSelection(generation, initialSelectionNetwork ?: currentNetworkGeneration, it)
        }
        setRunning(true, mode)
        MeowDiagnostics.log(TAG, "markServiceStarted generation=$generation mode=$mode")
        return generation
    }

    @Synchronized
    fun nextStartToken(reason: String): Long {
        val token = runtimeStartGeneration.incrementAndGet()
        MeowDiagnostics.log(TAG, "nextStartToken token=$token reason=$reason")
        return token
    }

    @Synchronized
    fun cancelStartTokens(reason: String): Long {
        val token = runtimeStartGeneration.incrementAndGet()
        MeowDiagnostics.log(TAG, "cancelStartTokens token=$token reason=$reason")
        return token
    }

    fun isStartTokenCurrent(token: Long): Boolean = runtimeStartGeneration.get() == token

    fun markServiceStopped(generation: Long, reason: String) {
        val currentGeneration = activeRuntimeGeneration
        if (generation != 0L && generation != currentGeneration) {
            MeowDiagnostics.log(
                TAG,
                "markServiceStopped ignored stale generation=$generation current=$currentGeneration reason=$reason",
            )
            return
        }
        activeRuntimeGeneration = 0
        clearRuntimeExclusionTags(currentGeneration)
        urlTestAttribution.clear()
        notificationLatencyCache.clear()
        cleanupStandaloneClient()
        // The stop event must still identify the probe that just ended. Dart
        // keeps its URLTest measurements instead of clearing them like a VPN.
        setRunning(false, eventRuntimeGeneration = currentGeneration)
        MeowDiagnostics.log(TAG, "markServiceStopped generation=$generation reason=$reason")
        notifyStopWaiters(true)
    }

    fun forceMarkServiceStopped(reason: String) {
        val previousGeneration = activeRuntimeGeneration
        activeRuntimeGeneration = 0
        clearRuntimeExclusionTags(previousGeneration)
        urlTestAttribution.clear()
        notificationLatencyCache.clear()
        cleanupStandaloneClient()
        setRunning(false, eventRuntimeGeneration = previousGeneration)
        MeowDiagnostics.log(
            TAG,
            "forceMarkServiceStopped previousGeneration=$previousGeneration reason=$reason",
        )
        notifyStopWaiters(true)
    }

    fun awaitStopped(timeoutMs: Long = 8_500L, callback: (Boolean) -> Unit) {
        var fired = false
        lateinit var waiter: (Boolean) -> Unit
        waiter = { success ->
            if (!fired) {
                fired = true
                callback(success && !running && activeRuntimeGeneration == 0L &&
                    !MeowBoxService.hasActiveRuntimeOwner())
            }
        }
        synchronized(stopWaiterLock) {
            stopWaiters += waiter
        }
        // Register first to avoid losing a completion between the status check
        // and waiter registration. running=false alone may be a fail() event.
        if (!running && activeRuntimeGeneration == 0L && !MeowBoxService.hasActiveRuntimeOwner()) {
            val removed = synchronized(stopWaiterLock) { stopWaiters.remove(waiter) }
            if (removed) mainHandler.post { waiter(true) }
        }
        mainHandler.postDelayed({
            val removed = synchronized(stopWaiterLock) {
                stopWaiters.remove(waiter)
            }
            if (removed) {
                waiter(false)
            }
        }, timeoutMs)
    }

    fun notifyStopWaiters(success: Boolean) {
        val waiters = synchronized(stopWaiterLock) {
            stopWaiters.toList().also { stopWaiters.clear() }
        }
        for (waiter in waiters) {
            mainHandler.post { waiter(success) }
        }
    }

    fun log(level: String, message: String) {
        val safeMessage = MeowLogSanitizer.redact(message)
        when (level.lowercase()) {
            "error" -> Log.e(TAG, safeMessage)
            "debug" -> Log.d(TAG, safeMessage)
            else -> Log.i(TAG, safeMessage)
        }
        MeowDiagnostics.log(TAG, "nativeLog level=$level message=$message")
        emit(mapOf("type" to runtimeEventNativeLog, "level" to level, "message" to message))
    }

    // Keep diagnostics, selection and URLTest callbacks connected for the
    // native foreground service even when status sampling is suspended.
    private fun shouldCommandClientBeConnected(): Boolean = running

    private fun syncGroupSnapshotMode(refresh: Boolean = false) {
        synchronized(groupSnapshotModeLock) {
            val client = commandClient ?: return
            val compact = !hasVisibleFlutterUi()
            if (compact) mainHandler.post { lastEmittedGroupsPayload = null }
            runCatching {
                setCompactGroupSnapshots?.invoke(client, compact)
                if (refresh && !compact) refreshGroupSnapshots?.invoke(client)
            }
                .onFailure { MeowDiagnostics.log(TAG, "could not change proxy group snapshot mode", it) }
        }
    }

    private fun handleCommandClientConnected(epoch: Long) {
        if (!commandClientLifecycle.onConnected(epoch)) {
            MeowDiagnostics.log(
                TAG,
                "command_stream_connected stale=true epoch=$epoch " +
                    "current=${commandClientLifecycle.currentEpoch()}",
            )
            return
        }
        if (!shouldCommandClientBeConnected()) {
            MeowDiagnostics.log(
                TAG,
                "command_stream_connected expected=false epoch=$epoch reason=not_desired",
            )
            disconnectClient()
            return
        }
        Log.i(TAG, "command client connected epoch=$epoch")
        MeowDiagnostics.log(TAG, "command_stream_connected epoch=$epoch")
        emit(mapOf("type" to runtimeEventClient, "connected" to true))
    }

    private fun handleCommandClientDisconnected(epoch: Long, message: String?) {
        val decision = commandClientLifecycle.onDisconnected(
            callbackEpoch = epoch,
            shouldConnect = shouldCommandClientBeConnected(),
        )
        when (decision.kind) {
            CommandDisconnectKind.STALE -> {
                MeowDiagnostics.log(
                    TAG,
                    "command_stream_disconnect stale=true epoch=$epoch " +
                        "current=${commandClientLifecycle.currentEpoch()}",
                )
            }
            CommandDisconnectKind.DUPLICATE -> {
                MeowDiagnostics.log(
                    TAG,
                    "command_stream_disconnect duplicate=true epoch=$epoch",
                )
            }
            CommandDisconnectKind.EXPECTED -> {
                if (commandClientLifecycle.isCurrent(epoch)) {
                    commandClient = null
                }
                Log.i(TAG, "command client disconnected expected=true epoch=$epoch")
                MeowDiagnostics.log(
                    TAG,
                    "command_stream_disconnect expected=true epoch=$epoch",
                )
                emit(
                    mapOf(
                        "type" to runtimeEventClient,
                        "connected" to false,
                        "expected" to true,
                    ),
                )
            }
            CommandDisconnectKind.UNEXPECTED -> {
                if (commandClientLifecycle.isCurrent(epoch)) {
                    commandClient = null
                }
                Log.w(TAG, "command client disconnected unexpected=true epoch=$epoch message=$message")
                MeowDiagnostics.log(
                    TAG,
                    "command_stream_disconnect unexpected=true epoch=$epoch error=${message.orEmpty()}",
                )
                // Do not forward EOF as a user-facing error. Flutter only needs
                // to know that diagnostics are recovering in the background.
                emit(
                    mapOf(
                        "type" to runtimeEventClient,
                        "connected" to false,
                        "recovering" to true,
                    ),
                )
                scheduleCommandClientReconnect(decision)
            }
        }
    }

    private fun scheduleCommandClientReconnect(decision: CommandDisconnectDecision) {
        if (!decision.scheduleReconnect) return
        lateinit var reconnect: Runnable
        reconnect = Runnable {
            val claimed = synchronized(commandReconnectLock) {
                if (commandReconnectRunnable !== reconnect) {
                    false
                } else {
                    commandReconnectRunnable = null
                    true
                }
            }
            if (!claimed) return@Runnable
            if (!commandClientLifecycle.claimReconnect(
                    callbackEpoch = decision.epoch,
                    shouldConnect = shouldCommandClientBeConnected(),
                )
            ) {
                MeowDiagnostics.log(
                    TAG,
                    "command_stream_reconnect cancelled=true epoch=${decision.epoch}",
                )
                return@Runnable
            }
            connectClient()
        }
        synchronized(commandReconnectLock) {
            commandReconnectRunnable?.let(mainHandler::removeCallbacks)
            commandReconnectRunnable = reconnect
        }
        MeowDiagnostics.log(
            TAG,
            "command_stream_reconnect attempt=${decision.reconnectAttempt} " +
                "delayMs=${decision.reconnectDelayMs} epoch=${decision.epoch}",
        )
        mainHandler.postDelayed(reconnect, decision.reconnectDelayMs)
    }

    private fun cancelCommandClientReconnect(reason: String) {
        val reconnect = synchronized(commandReconnectLock) {
            commandReconnectRunnable.also { commandReconnectRunnable = null }
        }
        if (reconnect != null) {
            mainHandler.removeCallbacks(reconnect)
            MeowDiagnostics.log(TAG, "command_stream_reconnect cancelled=true reason=$reason")
        }
        commandClientLifecycle.cancelReconnect()
    }

    fun connectClient() {
        commandLanes.stream.execute {
            val epoch = commandClientLifecycle.beginConnect(
                shouldConnect = shouldCommandClientBeConnected(),
            ) ?: return@execute
            var client: CommandClient? = null
            try {
                MeowApplication.ensureLibboxSetup()
                Log.i(TAG, "connecting command client epoch=$epoch")
                MeowDiagnostics.log(TAG, "command_stream_connecting epoch=$epoch")
                val options = CommandClientOptions().apply {
                    addCommand(Libbox.CommandGroup)
                    addCommand(Libbox.CommandLog)
                    addCommand(Libbox.CommandStatus)
                    addCommand(Libbox.CommandURLTest)
                    statusInterval = ADAPTIVE_STATUS_INTERVAL
                }
                client = Libbox.newCommandClient(createCommandClientHandler(epoch), options)
                commandClient = client
                syncGroupSnapshotMode()
                client.connect()
            } catch (error: Throwable) {
                if (commandClientLifecycle.isCurrent(epoch) && commandClient === client) {
                    commandClient = null
                }
                val decision = commandClientLifecycle.onDisconnected(
                    callbackEpoch = epoch,
                    shouldConnect = shouldCommandClientBeConnected(),
                )
                Log.w(TAG, "command client connect failed epoch=$epoch", error)
                MeowDiagnostics.log(TAG, "command_stream_connect_failed epoch=$epoch", error)
                runCatching { client?.disconnect() }
                if (decision.kind == CommandDisconnectKind.UNEXPECTED) {
                    emit(
                        mapOf(
                            "type" to runtimeEventClient,
                            "connected" to false,
                            "recovering" to true,
                        ),
                    )
                    scheduleCommandClientReconnect(decision)
                }
            }
        }
    }

    fun disconnectClient() {
        cancelCommandClientReconnect("async_disconnect")
        commandLanes.stream.execute {
            disconnectClientOnExecutor("async")
        }
    }

    fun disconnectClientBlocking(timeoutMs: Long = 1_500L): Boolean {
        cancelCommandClientReconnect("blocking_disconnect")
        val latch = CountDownLatch(1)
        commandLanes.stream.execute {
            try {
                disconnectClientOnExecutor("blocking")
            } finally {
                latch.countDown()
            }
        }
        return runCatching { latch.await(timeoutMs, TimeUnit.MILLISECONDS) }
            .getOrDefault(false)
    }

    private fun disconnectClientOnExecutor(reason: String) {
        cancelCommandClientReconnect(reason)
        val disconnectEpoch = commandClientLifecycle.beginExpectedDisconnect()
        val client = commandClient
        commandClient = null
        if (client == null) {
            commandClientLifecycle.finishExpectedDisconnect(disconnectEpoch)
            return
        }
        Log.i(TAG, "disconnecting command client reason=$reason")
        MeowDiagnostics.log(TAG, "disconnecting command client reason=$reason")
        try {
            client.disconnect()
            MeowDiagnostics.log(
                TAG,
                "command_stream_disconnect expected=true reason=$reason epoch=$disconnectEpoch",
            )
        } catch (error: Throwable) {
            Log.w(TAG, "command client disconnect failed reason=$reason", error)
            MeowDiagnostics.log(TAG, "command client disconnect failed reason=$reason", error)
        } finally {
            commandClientLifecycle.finishExpectedDisconnect(disconnectEpoch)
            emit(
                mapOf(
                    "type" to runtimeEventClient,
                    "connected" to false,
                    "expected" to true,
                ),
            )
        }
    }

    private val standaloneClients = StandaloneCommandClients(
        create = { Libbox.newStandaloneCommandClient() },
        disconnect = { client: CommandClient -> client.disconnect(); Unit },
    )

    private fun cleanupStandaloneClient() {
        standaloneClients.clear()
    }

    private fun <T> withStandaloneCommandClient(block: (CommandClient) -> T): T {
        MeowApplication.ensureLibboxSetup()
        return standaloneClients.control(block)
    }

    private fun <T> withLookupCommandClient(block: (CommandClient) -> T): T {
        MeowApplication.ensureLibboxSetup()
        return standaloneClients.lookup(block)
    }

    private val liveExclusionGate = LiveUrlTestExclusionGate()
    private val runtimeExclusionTags = AtomicReference<Pair<Long, Set<String>?>>()
    @Volatile private var networkServerExclusions: Pair<Long, Set<String>>? = null

    private fun clearRuntimeExclusionTags(generation: Long) {
        runtimeExclusionTags.updateAndGet { if (it?.first == generation) null else it }
    }

    internal fun networkServerExcludedTags(runtime: Long): Set<String> =
        networkServerExclusions?.takeIf { it.first == runtime }?.second.orEmpty()

    internal fun selectOutboundOnServiceLane(groupTag: String, outboundTag: String) {
        // This client's owner is the service's lifecycle executor, separate
        // from the standalone client used by URLTest and Dart queries.
        withLookupCommandClient { it.selectOutbound(groupTag, outboundTag) }
    }

    fun setUrlTestExcludedOutbounds(tags: List<String>, runtimeGeneration: Long, callback: (Result<Unit>) -> Unit) {
        commandExecutor.execute {
            // The profile may include servers pruned before the core started.
            // The live RPC requires every submitted tag to be a loaded leaf.
            val eligible = runtimeExclusionTags.get()?.takeIf { it.first == runtimeGeneration }?.second
            val liveTags = if (eligible == null) tags else tags.filter(eligible::contains)
            val result = runCatching {
                withStandaloneCommandClient { client ->
                    liveExclusionGate.apply(
                        runtimeGeneration,
                        liveTags,
                        { if (running) activeRuntimeGeneration else 0L },
                        { (client.javaClass.getMethod("getStartedAt").invoke(client) as Number).toLong() },
                    ) { excluded, stamp ->
                        val request = JSONObject()
                            .put("excluded_tags", org.json.JSONArray(excluded))
                            .put("expected_started_at", stamp)
                        // Keep compilation compatible with the previous AAR; an old
                        // core fails explicitly instead of pretending the policy applied.
                        client.javaClass.getMethod("setURLTestExcludedOutboundsJSON", String::class.java)
                            .invoke(client, request.toString())
                    }
                }
            }.map {
                networkServerExclusions = runtimeGeneration to liveTags.toSet()
            }
            mainHandler.post { callback(result) }
        }
    }

    fun selectOutbound(groupTag: String, outboundTag: String, callback: (Result<Unit>) -> Unit) {
        log("info", "libbox selectOutbound group=$groupTag outbound=$outboundTag")
        val operationGeneration = activeRuntimeGeneration
        val queuedAt = SystemClock.uptimeMillis()
        commandExecutor.execute {
            val startedAt = SystemClock.uptimeMillis()
            var result = runCatching {
                check(operationGeneration > 0L && operationGeneration == activeRuntimeGeneration && running) {
                    "stale runtime before select outbound"
                }
                withStandaloneCommandClient { client ->
                    client.selectOutbound(groupTag, outboundTag)
                }
            }
            if (result.isSuccess && operationGeneration != activeRuntimeGeneration) {
                result = Result.failure(IllegalStateException("stale runtime after select outbound"))
            }
            log("debug", "selector RPC queueMs=${startedAt - queuedAt} rpcMs=${SystemClock.uptimeMillis() - startedAt}")
            result.onFailure {
                log("error", "libbox selectOutbound failed group=$groupTag outbound=$outboundTag error=${it.message}")
            }
            mainHandler.post { callback(result.map { Unit }) }
        }
    }

    fun querySelectedOutbounds(callback: (Result<Map<String, Any?>>) -> Unit) {
        val generation = activeRuntimeGeneration
        commandExecutor.execute {
            // The core can capture a group snapshot before its callback runs.
            // Keep the context of this stream through delivery to the caller.
            val queryNetwork = currentNetworkGeneration
            val queryRevision = runtimeStateRevision
            fun queryIsCurrent(): Boolean = running && generation == activeRuntimeGeneration &&
                queryNetwork == currentNetworkGeneration && queryRevision == runtimeStateRevision

            val result = runCatching {
                check(generation > 0L && queryIsCurrent()) {
                    "stale context before selector query"
                }
                val ready = CountDownLatch(1)
                val snapshot = AtomicReference<Map<String, String>?>()
                val handler = object : CommandClientHandler {
                    override fun connected() = Unit
                    override fun disconnected(message: String?) { ready.countDown() }
                    override fun clearLogs() = Unit
                    override fun initializeClashMode(modeList: StringIterator?, currentMode: String?) = Unit
                    override fun setDefaultLogLevel(level: Int) = Unit
                    override fun updateClashMode(newMode: String?) = Unit
                    override fun writeConnectionEvents(events: io.nekohasekai.libbox.ConnectionEvents?) = Unit
                    override fun writeURLTestUpdate(message: URLTestUpdate?) = Unit
                    override fun writeOutbounds(message: OutboundGroupItemIterator?) = Unit
                    override fun writeLogs(messageList: LogIterator?) = Unit
                    override fun writeStatus(message: StatusMessage?) = Unit
                    override fun writeGroups(message: OutboundGroupIterator?) {
                        if (message == null) return
                        if (!queryIsCurrent()) {
                            ready.countDown()
                            return
                        }
                        val selected = mutableMapOf<String, String>()
                        while (message.hasNext()) {
                            val group = message.next()
                            val tag = group.tag ?: continue
                            val member = group.selected ?: continue
                            if (member.isNotBlank()) selected[tag] = member
                        }
                        if (!queryIsCurrent()) {
                            ready.countDown()
                            return
                        }
                        val committed = committedNetworkServerTag(generation, queryNetwork)
                        if (committed != null && selected["select"] != committed) return
                        snapshot.compareAndSet(null, selected)
                        ready.countDown()
                    }
                }
                val options = CommandClientOptions().apply { addCommand(Libbox.CommandGroup) }
                val client = Libbox.newCommandClient(handler, options)
                val deadline = SystemClock.uptimeMillis() + 4_000L
                val timeout = Runnable {
                    runCatching { client.disconnect() }
                    ready.countDown()
                }
                mainHandler.postDelayed(timeout, 4_000L)
                try {
                    check(queryIsCurrent()) { "stale context before connecting selector query" }
                    client.connect()
                    check(ready.await((deadline - SystemClock.uptimeMillis()).coerceAtLeast(0L), TimeUnit.MILLISECONDS)) {
                        "selector query timed out"
                    }
                    check(queryIsCurrent()) { "stale context after selector query" }
                    mapOf(
                        "runtimeGeneration" to generation,
                        "networkGeneration" to queryNetwork,
                        "runtimeStateRevision" to queryRevision,
                        "selectedOutbounds" to checkNotNull(snapshot.get()) { "selector query disconnected" },
                    )
                } finally {
                    mainHandler.removeCallbacks(timeout)
                    runCatching { client.disconnect() }
                }
            }
            mainHandler.post {
                callback(result.mapCatching { selected ->
                    check(queryIsCurrent()) { "stale selector query before delivery" }
                    selected
                })
            }
        }
    }

    fun urlTest(
        groupTag: String,
        targetOutboundTag: String,
        priorityOutboundTag: String,
        excludeOutboundTag: String,
        url: String,
        timeoutMillis: Int,
        concurrency: Int,
        deadlineMillis: Int,
        force: Boolean,
        mode: String = "background",
        includeOutboundTags: List<String> = emptyList(),
        logicalSessionId: String = "",
        physicalNetworkEpoch: Long = 0L,
        notificationStartup: Boolean = false,
        notificationStartupToken: Long = 0L,
        startupLeaseToken: Long = 0L,
        canDispatch: () -> Boolean = { true },
        callback: (Result<Unit>) -> Unit,
    ) {
        interactiveUrlTestUntilMs = maxOf(interactiveUrlTestUntilMs,
            SystemClock.uptimeMillis() + deadlineMillis.toLong().coerceIn(500L, 120_000L) + 5_000L)
        log(
            "info",
            "libbox urlTest group=$groupTag target=$targetOutboundTag priority=$priorityOutboundTag " +
                "timeoutMs=$timeoutMillis concurrency=$concurrency deadlineMs=$deadlineMillis",
        )
        val operationGeneration = activeRuntimeGeneration
        val operationNetworkGeneration = networkGeneration.get()
        val operationSelectionEpoch = MeowBoxService.notificationSelectionEpoch(operationGeneration)
        val requestId = logicalSessionId.ifEmpty {
            "native-${operationGeneration}-${operationNetworkGeneration}-${urlTestRequestSequence.incrementAndGet()}"
        }
        var startupClaims = if (notificationStartup || startupLeaseToken != 0L) emptyList() else
            MeowBoxService.onClientUrlTestRequested(groupTag, targetOutboundTag, includeOutboundTags, excludeOutboundTag, deadlineMillis, requestId)
        commandExecutor.execute {
            var result: Result<Unit> = runCatching {
                check(operationGeneration > 0L && operationGeneration == activeRuntimeGeneration && running) {
                    "stale runtime before URL test"
                }
                check(operationNetworkGeneration == networkGeneration.get()) { "stale network before URL test" }
                check(canDispatch()) { "stale recovery before URL test" }
                if (notificationStartup && !MeowBoxService.validateNativeStartup(
                        notificationStartupToken, operationGeneration, operationNetworkGeneration, operationSelectionEpoch,
                    )) throw StartupUrlTestLeaseExpiredException()
                if (startupLeaseToken != 0L) {
                    startupClaims = MeowBoxService.dispatchStartupUrlTest(
                        startupLeaseToken, operationGeneration, operationNetworkGeneration,
                        groupTag, targetOutboundTag, includeOutboundTags, excludeOutboundTag, deadlineMillis, requestId,
                    ) ?: throw StartupUrlTestLeaseExpiredException()
                }
                urlTestAttribution.register(requestId, operationGeneration, operationNetworkGeneration,
                    operationSelectionEpoch)
                withStandaloneCommandClient { client ->
                    if (includeOutboundTags.isEmpty() && requestId.isEmpty()) {
                        client.urlTestWithMode(
                            groupTag, targetOutboundTag, priorityOutboundTag,
                            excludeOutboundTag, url, timeoutMillis, concurrency,
                            deadlineMillis, force, mode,
                        )
                    } else {
                        val requestJson = JSONObject()
                            .put("outboundTag", groupTag)
                            .put("targetOutboundTag", targetOutboundTag)
                            .put("priorityOutboundTag", priorityOutboundTag)
                            .put("excludeOutboundTag", excludeOutboundTag)
                            .put("urlTestUrl", url)
                            .put("timeoutMillis", timeoutMillis)
                            .put("concurrency", concurrency)
                            .put("deadlineMillis", deadlineMillis)
                            .put("force", force)
                            .put("mode", mode)
                            .put("includeOutboundTags", org.json.JSONArray(includeOutboundTags))
                            .put("logicalSessionId", requestId)
                            .put("physicalNetworkEpoch", physicalNetworkEpoch.toString())
                            .toString()
                        client.urlTestWithRequestJSON(requestJson)
                    }
                }
            }
            if (operationGeneration != activeRuntimeGeneration) {
                result = Result.failure(IllegalStateException("stale runtime after URL test"))
            }
            result.onFailure {
                startupClaims.forEach { (notification, token) -> notification.onClientUrlTestDispatchFailed(token) }
                val stale = operationGeneration != activeRuntimeGeneration || !running
                log(
                    if (stale) "debug" else "error",
                    "libbox urlTest failed group=$groupTag stale=$stale error=${it.message}",
                )
            }
            mainHandler.post { callback(result.map { Unit }) }
        }
    }

    fun cancelUrlTest(
        groupTag: String,
        targetOutboundTag: String,
        callback: (Result<Unit>) -> Unit,
    ) {
        val operationGeneration = activeRuntimeGeneration
        commandExecutor.execute {
            val result = runCatching {
                check(operationGeneration > 0L && operationGeneration == activeRuntimeGeneration && running) {
                    "stale runtime before URL test cancellation"
                }
                withStandaloneCommandClient { client ->
                    client.cancelURLTest(groupTag, targetOutboundTag)
                }
            }
            mainHandler.post { callback(result.map { Unit }) }
        }
    }

    fun lookupOutboundExternalInfo(outboundTag: String, callback: (Result<Map<String, String>>) -> Unit) {
        val operationGeneration = activeRuntimeGeneration
        lookupTasks.execute(
            task = {
                check(operationGeneration > 0L && operationGeneration == activeRuntimeGeneration && running) {
                    "stale runtime before outbound IP lookup"
                }
                val result = fetchOutboundExternalInfo(outboundTag)
                check(operationGeneration == activeRuntimeGeneration) {
                    "stale runtime after outbound IP lookup"
                }
                result
            },
            callback = callback,
        )
    }

    fun fetchUrlViaOutbound(
        outboundTag: String,
        url: String,
        headers: Map<String, String>,
        maxBytes: Int,
        timeoutMillis: Int,
        callback: (Result<Map<String, Any?>>) -> Unit,
    ) {
        val operationGeneration = activeRuntimeGeneration
        lookupTasks.execute(
            task = {
                check(operationGeneration > 0L && operationGeneration == activeRuntimeGeneration && running) {
                    "stale runtime before outbound HTTP fetch"
                }
                val result = fetchUrlViaOutbound(
                    outboundTag = outboundTag,
                    url = url,
                    headersJson = JSONObject(headers).toString(),
                    maxBytes = maxBytes,
                    timeoutMillis = timeoutMillis,
                )
                check(operationGeneration == activeRuntimeGeneration) {
                    "stale runtime after outbound HTTP fetch"
                }
                result
            },
            callback = callback,
        )
    }

    fun reloadService(callback: (Result<Unit>) -> Unit) {
        commandExecutor.execute {
            val result = runCatching {
                withStandaloneCommandClient { client ->
                    client.serviceReload()
                }
            }
            mainHandler.post { callback(result.map { Unit }) }
        }
    }

    fun emitNetworkChanged(
        reason: String,
        description: String,
        interfaceName: String?,
        interfaceIndex: Int,
        networkGeneration: Long,
        networkHandle: Long = 0L,
    ) {
        noteNetworkGeneration(networkGeneration)
        if (networkGeneration != currentNetworkGeneration) return
        val event = mapOf(
            "type" to runtimeEventNetwork,
            "reason" to reason,
            "description" to description,
            "interfaceName" to interfaceName,
            "interfaceIndex" to interfaceIndex,
            "networkGeneration" to networkGeneration,
            "networkHandle" to networkHandle,
            "uptimeMs" to SystemClock.uptimeMillis(),
        )
        latestNetworkEvent.updateAndGet { previous ->
            if ((previous?.get("networkGeneration") as? Long ?: 0L) > networkGeneration) previous else event
        }
        emitCurrentNetwork()
    }

    private fun emitCurrentNetwork() {
        mainHandler.post {
            val event = latestNetworkEvent.get() ?: return@post
            if (event["networkGeneration"] == currentNetworkGeneration) eventSink?.success(event)
        }
    }

    fun noteNetworkGeneration(networkGeneration: Long) {
        val previous = this.networkGeneration.getAndUpdate { current ->
            maxOf(current, networkGeneration)
        }
        if (networkGeneration > previous) {
            urlTestAttribution.clear()
            notificationLatencyCache.clear()
            MeowBoxService.noteNetworkGeneration(networkGeneration)
        }
    }

    private fun emit(payload: Map<String, Any?>) {
        mainHandler.post {
            eventSink?.success(payload)
        }
    }

    private fun captureLogDelivery(epoch: Long): RuntimeLogDeliveryContext<EventChannel.EventSink>? =
        eventSinkRegistry.capture()?.let { RuntimeLogDeliveryContext(it, epoch, activeRuntimeGeneration) }

    private fun emitCommandLog(
        context: RuntimeLogDeliveryContext<EventChannel.EventSink>,
        payload: Map<String, Any?>,
        journalStale: Boolean = false,
    ) {
        mainHandler.post {
            val target = context.resolve(eventSinkRegistry, activeRuntimeGeneration, commandClientLifecycle::acceptsEvents)
                ?: return@post
            if (target.staleRuntime && !journalStale) return@post
            target.sink.success(payload + mapOf(
                "runtimeGeneration" to context.runtimeGeneration,
                "staleRuntime" to target.staleRuntime,
            ))
        }
    }

    private fun emitCoalescedStatus(lease: Long, payload: Map<String, Any?>) {
        if (statusEvents.offer(lease, payload)) mainHandler.post { drainStatusEvent(lease) }
    }

    private fun emitCoalescedGroups(snapshot: GroupsSnapshot) {
        val latest = latestGroupsSnapshot.updateAndGet { previous ->
            if (isCurrentGroupsSnapshot(snapshot) &&
                (previous == null || snapshot.revision > previous.revision)
            ) snapshot else previous
        }
        if (latest !== snapshot) return
        publishNotificationGroups(snapshot)
        if (snapshot.compact || !hasVisibleFlutterUi()) return
        if (snapshot.incrementalStream) {
            // The core throttles this stream. Deliver frames in order so an
            // item measured in one frame survives the next selection update.
            val sink = eventSink ?: return
            mainHandler.post {
                if (eventSink === sink && hasVisibleFlutterUi() && isCurrentGroupsSnapshot(snapshot)) {
                    sink.success(snapshot.payload)
                }
            }
            return
        }
        if (!groupsEventScheduled.compareAndSet(false, true)) {
            return
        }
        mainHandler.post { drainGroupsEvent() }
    }

    private fun drainStatusEvent(lease: Long) {
        val snapshot = statusEvents.snapshot(lease) ?: return
        val payload = snapshot.payload
        if (!hasVisibleFlutterUi() || !running || payload == null ||
            payload["runtimeGeneration"] != activeRuntimeGeneration || payload == snapshot.lastEmitted
        ) {
            finishStatusEvent(lease, payload, emitted = false)
            return
        }
        val now = SystemClock.uptimeMillis()
        val remaining = STATUS_EVENT_THROTTLE_MS - (now - lastStatusEventUptimeMs)
        if (remaining > 0) {
            mainHandler.postDelayed({ drainStatusEvent(lease) }, remaining)
            return
        }
        if (!statusEvents.isCurrent(lease)) return
        lastStatusEventUptimeMs = now
        var emitted = false
        try {
            val sink = eventSink ?: return
            sink.success(payload)
            emitted = true
        } finally {
            finishStatusEvent(lease, payload, emitted)
        }
    }

    private fun finishStatusEvent(lease: Long, payload: Map<String, Any?>?, emitted: Boolean) {
        if (statusEvents.finish(lease, payload, emitted)) {
            mainHandler.post { drainStatusEvent(lease) }
        }
    }

    private fun drainGroupsEvent() {
        val snapshot = latestGroupsSnapshot.get()
        val payload = snapshot?.takeIf {
            !it.compact && !it.incrementalStream && hasVisibleFlutterUi() && isCurrentGroupsSnapshot(it)
        }?.payload
        if (payload == null || payload == lastEmittedGroupsPayload) {
            finishGroupsEvent(snapshot)
            return
        }
        val now = SystemClock.uptimeMillis()
        val throttleMs = if (now < interactiveUrlTestUntilMs) {
            GROUPS_EVENT_THROTTLE_TEST_MS
        } else GROUPS_EVENT_THROTTLE_COOL_MS
        val remaining = throttleMs - (now - lastGroupsEventUptimeMs)
        if (remaining > 0) {
            mainHandler.postDelayed({ drainGroupsEvent() }, remaining)
            return
        }
        lastGroupsEventUptimeMs = now
        lastEmittedGroupsPayload = payload
        eventSink?.success(payload)
        finishGroupsEvent(snapshot)
    }

    private fun finishGroupsEvent(snapshot: GroupsSnapshot?) {
        groupsEventScheduled.set(false)
        val latest = latestGroupsSnapshot.get()
        if (latest !== snapshot && latest != null && !latest.compact && !latest.incrementalStream &&
            hasVisibleFlutterUi() && isCurrentGroupsSnapshot(latest) &&
            groupsEventScheduled.compareAndSet(false, true)
        ) {
            mainHandler.post { drainGroupsEvent() }
        }
    }

    private fun emitCurrentState(
        error: String? = null,
        eventRuntimeGeneration: Long? = null,
        snapshot: Map<String, Any?> = runtimeStateSnapshot(),
    ) {
        emit(
            snapshot + mapOf(
                "type" to runtimeEventState,
                "runtimeGeneration" to (eventRuntimeGeneration ?: snapshot["runtimeGeneration"]),
                "recordedServiceAlive" to MeowApplication.isRecordedServiceAlive(),
                "activeRuntimeOwner" to MeowBoxService.hasActiveRuntimeOwner((snapshot["mode"] as? String)?.takeIf { it.isNotBlank() }),
                "error" to error,
            ),
        )
    }

    private fun emitCurrentStatus(includeRates: Boolean = true) {
        val (lease, payload) = synchronized(this) {
            statusEvents.generation() to mapOf(
                "type" to runtimeEventStatus,
                "runtimeGeneration" to statusRuntimeGeneration,
                "uplink" to if (includeRates) uplink else 0L,
                "downlink" to if (includeRates) downlink else 0L,
                "uplinkTotal" to uplinkTotal,
                "downlinkTotal" to downlinkTotal,
                "trafficAvailable" to trafficAvailable,
            )
        }
        mainHandler.post {
            if (statusEvents.isCurrent(lease)) eventSink?.success(payload)
        }
    }

    private fun emitCurrentGroups() {
        mainHandler.post {
            latestGroupsSnapshot.get()
                ?.takeIf {
                    !it.compact && !it.incrementalStream && hasVisibleFlutterUi() && isCurrentGroupsSnapshot(it)
                }
                ?.let { eventSink?.success(it.payload) }
        }
    }

    internal fun replayNotificationGroups(runtime: Long, network: Long) {
        latestGroupsSnapshot.get()?.takeIf { it.runtime == runtime && it.network == network }
            ?.let(::publishNotificationGroups)
    }

    private fun publishNotificationGroups(snapshot: GroupsSnapshot) {
        if (!isCurrentGroupsSnapshot(snapshot)) return
        MeowBoxService.publishNotificationGroupsSnapshot(
            snapshot.groups, snapshot.latencyHistory, snapshot.runtime, snapshot.network, snapshot.revision,
        )
    }

    private fun isCurrentGroupsSnapshot(snapshot: GroupsSnapshot): Boolean =
        snapshot.runtime == activeRuntimeGeneration && snapshot.network == currentNetworkGeneration

    private fun fetchOutboundExternalInfo(outboundTag: String): Map<String, String> {
        val normalizedTag = outboundTag.trim()
        require(normalizedTag.isNotEmpty()) { "Outbound tag is empty" }
        val info = withLookupCommandClient { client ->
            val externalInfo = client.lookupOutboundExternalInfo(normalizedTag)
            (externalInfo.ip?.trim().orEmpty()) to (externalInfo.countryCode?.trim().orEmpty())
        }
        return buildMap {
            val ip = info.first
            val countryCode = info.second
            if (ip.isNotEmpty()) {
                put("ip", ip)
            }
            if (countryCode.isNotEmpty()) {
                put("countryCode", countryCode)
            }
        }
    }

    private fun fetchUrlViaOutbound(
        outboundTag: String,
        url: String,
        headersJson: String,
        maxBytes: Int,
        timeoutMillis: Int,
    ): Map<String, Any?> = withLookupCommandClient { client ->
        val method = client.javaClass.methods.firstOrNull { candidate ->
            candidate.parameterCount == 5 &&
                candidate.name.equals("fetchURLViaOutbound", ignoreCase = true)
        } ?: throw UnsupportedOperationException("Bundled libbox does not support outbound HTTP fetch")
        val response = method.invoke(
            client,
            outboundTag.trim(),
            url.trim(),
            headersJson,
            maxBytes,
            timeoutMillis,
        ) ?: error("Outbound HTTP fetch returned no response")
        val responseClass = response.javaClass
        fun value(getter: String): Any? = responseClass.methods
            .firstOrNull { it.parameterCount == 0 && it.name.equals(getter, ignoreCase = true) }
            ?.invoke(response)
        mapOf(
            "statusCode" to (value("getStatusCode") as? Number)?.toInt(),
            "body" to (value("getBody") as? ByteArray),
            "headersJson" to value("getHeaders")?.toString().orEmpty(),
            "finalUrl" to value("getFinalURL")?.toString().orEmpty(),
        )
    }
}
