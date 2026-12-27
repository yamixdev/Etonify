package com.etonify.meow_client.singbox

import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log
import io.nekohasekai.libbox.CommandServer
import io.nekohasekai.libbox.CommandServerHandler
import io.nekohasekai.libbox.Libbox
import io.nekohasekai.libbox.OverrideOptions
import io.nekohasekai.libbox.PlatformInterface
import io.nekohasekai.libbox.SystemProxyStatus
import com.etonify.meow_client.MeowApplication
import com.etonify.meow_client.MeowQuickSettingsTileService
import java.security.MessageDigest
import org.json.JSONObject
import java.util.concurrent.CopyOnWriteArraySet
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference

class MeowBoxService(
    private val service: Service,
    private val platformInterface: PlatformInterface,
) : CommandServerHandler {
    companion object {
        private const val TAG = "MeowBoxService"
        const val ACTION_START = "com.etonify.meow_client.singbox.START"
        const val ACTION_STOP = "com.etonify.meow_client.singbox.STOP"
        const val ACTION_RELOAD = "com.etonify.meow_client.singbox.RELOAD"
        const val ACTION_RESTART_CORE = "com.etonify.meow_client.singbox.RESTART_CORE"
        const val EXTRA_STOP_REASON = "stop_reason"
        const val EXTRA_TILE_START = "tile_start"
        const val EXTRA_SCHEDULED_RESTART = "scheduled_restart"
        const val EXTRA_EXPECTED_EXTERNAL_STOP_REVISION = "expected_external_stop_revision"
        private const val NOTIFICATION_ID = 42
        private const val COMMAND_CLIENT_DISCONNECT_TIMEOUT_MS = 1_000L
        private const val NATIVE_SERVICE_CLOSE_TIMEOUT_MS = 6_000L
        private const val COMMAND_SERVER_CLOSE_TIMEOUT_MS = 1_000L
        private const val RECOVERY_CLOSE_RETRY_DELAY_MS = 250L
        private const val RECOVERY_CLOSE_MAX_RETRIES = 36
        private const val TERMINAL_FORCE_STOP_DELAY_MS = 500L
        private const val NETWORK_WAIT_TIMEOUT_MS = 2_500L
        private const val NETWORK_WAIT_RETRY_DELAY_MS = 1_500L
        private const val NETWORK_WAIT_MAX_RETRIES = 5
        private const val POST_START_INTERFACE_REASSERT_DELAY_MS = 500L
        private const val RUNTIME_RECOVERY_MIN_INTERVAL_MS = 1_000L
        private const val WAKE_PROBE_DELAY_MS = 2_500L
        private const val NETWORK_HANDOVER_PROBE_RETRY_DELAY_MS = 5_000L
        private val NETWORK_SERVER_RETRY_DELAYS_MS = longArrayOf(250L, 750L, 1_500L)
        private const val MIN_SCREEN_OFF_BEFORE_PROBE_MS = 60_000L
        private val activeServices = CopyOnWriteArraySet<MeowBoxService>()

        fun requestStopAll(source: String) {
            for (boxService in activeServices) {
                boxService.requestStop(source)
            }
        }

        fun requestTerminalForceStopAll(source: String): Boolean {
            var requested = false
            for (boxService in activeServices) {
                if (boxService.ownsActiveRuntime()) {
                    requested = true
                    boxService.requestTerminalForceStop(source)
                }
            }
            MeowDiagnostics.log(
                TAG,
                "requestTerminalForceStopAll source=$source requested=$requested active=${activeServices.size}",
            )
            return requested
        }

        fun requestStopForMode(mode: String, source: String): Boolean {
            var requested = false
            for (boxService in activeServices) {
                if (boxService.currentMode() == mode) {
                    requested = true
                    boxService.requestStop(source)
                }
            }
            MeowDiagnostics.log(
                TAG,
                "requestStopForMode mode=$mode source=$source requested=$requested active=${activeServices.size}",
            )
            return requested
        }

        fun hasActiveRuntimeOwner(mode: String? = null): Boolean {
            return activeServices.any { service ->
                service.ownsActiveRuntime(mode)
            }
        }

        internal fun pendingRuntimeMode(): String? =
            activeServices.firstOrNull { it.hasPendingStart() }?.currentMode()

        fun onDefaultNetworkChanged(available: Boolean, committedGeneration: Long? = null) {
            for (boxService in activeServices) {
                val start = boxService.startRequest.get()
                if (SingboxController.running && boxService.ownsActiveRuntime() &&
                    start.startsRuntime && boxService.startTokenCurrent(start.token) &&
                    !boxService.runtimeStarting && boxService.nativeCloseTask == null
                ) {
                    if (available && committedGeneration != null && boxService.ownsActiveRuntime(RuntimeServiceModeResolver.VPN)) {
                        boxService.submitServiceTask("committed_network_server_selection") {
                            boxService.applyNetworkServerSelection(expectedNetwork = committedGeneration)
                        }
                    }
                    boxService.publishNetworkForeground(available, start.token)
                }
            }
        }

        internal fun updateNetworkServerPolicy(
            profileId: String? = null,
            onlyNetwork: ServerNetwork? = null,
            update: () -> NetworkServerPolicy,
            callback: (Result<NetworkServerPolicy>) -> Unit,
        ) {
            val owner = activeServices.firstOrNull { it.ownsActiveRuntime(RuntimeServiceModeResolver.VPN) }
            if (owner != null && owner.submitServiceTask("network_server_policy") {
                val result = runCatching(update)
                if (result.isSuccess) {
                    owner.applyNetworkServerSelection(
                        force = true,
                        profileId = profileId,
                        onlyNetwork = onlyNetwork,
                    )
                }
                owner.mainHandler.post { callback(result) }
            }) return
            callback(runCatching(update))
        }

        internal fun selectVpnOutbound(
            outboundTag: String,
            manualProfileId: String?,
            callback: (Result<Unit>) -> Unit,
        ): Boolean {
            val owner = activeServices.firstOrNull { it.ownsActiveRuntime(RuntimeServiceModeResolver.VPN) }
                ?: return false
            val runtime = SingboxController.activeRuntimeGeneration
            val requestedNetwork = if (manualProfileId != null && NetworkServerPreferences.read(manualProfileId).enabled) {
                MeowDefaultNetworkMonitor.serverNetworkSnapshot()
            } else null
            return owner.submitServiceTask("select_vpn_outbound") {
                val result = runCatching { owner.selectVpnOutbound(runtime, outboundTag, manualProfileId, requestedNetwork) }
                owner.mainHandler.post { callback(result) }
            }
        }

        private fun hasClosingRuntime(except: MeowBoxService? = null): Boolean =
            activeServices.any { it !== except && it.nativeCloseTask != null }

        /**
         * Flutter may be paused or its event sink detached while the VPN keeps
         * running. Keep the notification snapshot with the foreground service.
         */
        fun updateNotificationPresentation(arguments: Map<*, *>): Boolean {
            var updated = false
            for (boxService in activeServices) {
                updated = boxService.foregroundNotification.updatePresentation(arguments) || updated
                boxService.syncStatusSampling()
            }
            if (!updated) {
                MeowForegroundNotification.savePresentation(MeowApplication.application, arguments)
                updated = true
            }
            return updated
        }

        internal fun syncStatusSamplingForAll() {
            for (boxService in activeServices) boxService.syncStatusSampling()
        }

        private val setStatusSamplingPaused by lazy {
            // Bundled libbox versions without this binding continue to sample.
            runCatching {
                CommandServer::class.java.getMethod("setStatusSamplingPaused", Boolean::class.javaPrimitiveType)
            }.getOrNull()
        }

        fun publishNotificationTraffic(
            runtimeGeneration: Long,
            uplink: Long,
            downlink: Long,
            uplinkTotal: Long,
            downlinkTotal: Long,
            trafficAvailable: Boolean,
        ) {
            for (boxService in activeServices) {
                if (runtimeGeneration != SingboxController.activeRuntimeGeneration) return
                if (!boxService.ownsActiveRuntime() || boxService.serviceGeneration != runtimeGeneration) continue
                boxService.foregroundNotification.updateTraffic(
                    runtimeGeneration = runtimeGeneration,
                    uplink = uplink,
                    downlink = downlink,
                    uplinkTotal = uplinkTotal,
                    downlinkTotal = downlinkTotal,
                    trafficAvailable = trafficAvailable,
                )
            }
        }

        internal fun publishNotificationGroupsSnapshot(
            groups: List<Map<String, Any?>>,
            latencyHistory: List<Map<String, Any?>>,
            runtimeGeneration: Long,
            networkGeneration: Long,
            revision: Long,
        ) {
            val selected = groups.mapNotNull { group ->
                val tag = group["tag"] as? String ?: return@mapNotNull null
                val member = group["selected"] as? String ?: return@mapNotNull null
                tag to member
            }.toMap()
            for (boxService in activeServices) {
                if (boxService.ownsActiveRuntime() && boxService.serviceGeneration == runtimeGeneration) {
                    boxService.foregroundNotification.updateGroupsSnapshot(
                        selected, latencyHistory, runtimeGeneration, networkGeneration, revision,
                    )
                }
            }
        }

        fun publishNotificationUrlTestResult(
            tag: String?,
            delayMillis: Long,
            timeSeconds: Long,
            status: String?,
            runtimeGeneration: Long,
            networkGeneration: Long,
            measuredAtMillis: Long = timeSeconds * 1_000L,
            revision: Long = 0L,
            sessionId: Long = 0L,
            error: String = "",
            selectionEpoch: Long? = null,
            logicalSessionId: String = "",
        ) {
            for (boxService in activeServices) {
                if (!boxService.ownsActiveRuntime() || boxService.serviceGeneration != runtimeGeneration) continue
                boxService.foregroundNotification.onUrlTestResult(
                    tag = tag,
                    delayMillis = delayMillis,
                    timeSeconds = timeSeconds,
                    status = status,
                    runtimeGeneration = runtimeGeneration,
                    networkGeneration = networkGeneration,
                    measuredAtMillis = measuredAtMillis,
                    revision = revision,
                    sessionId = sessionId,
                    error = error,
                    selectionEpoch = selectionEpoch,
                    logicalSessionId = logicalSessionId,
                )
            }
        }

        fun requestNotificationLatencyRefresh(): Boolean {
            var accepted = false
            for (boxService in activeServices) {
                if (boxService.ownsActiveRuntime()) {
                    accepted = boxService.foregroundNotification.requestManualLatencyRefresh() || accepted
                }
            }
            return accepted
        }

        fun prepareStartupUrlTest(runtimeGeneration: Long, tags: Set<String>, callback: (Map<String?, Any?>) -> Unit) {
            val owner = activeServices.firstOrNull { it.ownsActiveRuntime() }
                ?: activeServices.firstOrNull {
                    runtimeGeneration == SingboxController.activeRuntimeGeneration &&
                        it.runtimeStarting && it.hasPendingStart()
                }
            if (owner == null) {
                callback(emptyMap())
                return
            }
            val prepare = {
                owner.foregroundNotification.prepareStartupUrlTest(runtimeGeneration, tags, callback)
            }
            // The core publishes running and groups before the service has
            // finished initializing the notification's startup ownership.
            if (owner.runtimeStarting &&
                !owner.foregroundNotification.canPrepareStartupUrlTest(runtimeGeneration, SingboxController.currentNetworkGeneration) &&
                owner.submitServiceTask("prepare_startup_url_test", task = prepare)
            ) return
            prepare()
        }

        internal fun noteNetworkGeneration(networkGeneration: Long) {
            for (boxService in activeServices) if (boxService.ownsActiveRuntime()) {
                boxService.foregroundNotification.onNetworkGenerationChanged(networkGeneration)
            }
        }

        internal fun onClientUrlTestRequested(group: String, target: String, included: List<String>, excluded: String, deadlineMillis: Int, requestId: String): List<Pair<MeowForegroundNotification, Long>> =
            activeServices.filter { it.ownsActiveRuntime() }.map { it.foregroundNotification }.mapNotNull { notification ->
                val token = notification.onClientUrlTestRequested(group, target, included, excluded, deadlineMillis, requestId)
                token?.let { token -> notification to token }
            }

        private fun notificationForGeneration(runtime: Long): MeowForegroundNotification? =
            activeServices.firstOrNull { it.ownsActiveRuntime() && it.serviceGeneration == runtime }?.foregroundNotification

        internal fun dispatchStartupUrlTest(token: Long, runtime: Long, network: Long, group: String, target: String,
            included: List<String>, excluded: String, deadlineMillis: Int, requestId: String,
        ): List<Pair<MeowForegroundNotification, Long>>? {
            val notification = notificationForGeneration(runtime) ?: return null
            val claim = notification.dispatchStartupUrlTest(token, runtime, network, group, target, included, excluded, deadlineMillis, requestId) ?: return null
            return listOf(notification to claim)
        }

        internal fun notificationSelectionEpoch(runtime: Long): Long =
            notificationForGeneration(runtime)?.currentSelectionEpoch ?: 0L

        internal fun validateNativeStartup(token: Long, runtime: Long, network: Long, selection: Long): Boolean =
            notificationForGeneration(runtime)?.validateNativeStartup(token, runtime, network, selection) == true

        internal fun onUrlTestSessionTerminal(
            requestId: String, runtime: Long, network: Long, outcome: NetworkHandoverProbeOutcome,
        ) {
            for (owner in activeServices) if (owner.ownsActiveRuntime() && owner.serviceGeneration == runtime)
                owner.foregroundNotification.onUrlTestSessionTerminal(requestId, runtime, network, outcome)
        }
    }

    private val executor = Executors.newSingleThreadExecutor()
    private val retryExecutor = Executors.newSingleThreadScheduledExecutor { runnable ->
        Thread(runnable, "MeowBoxStartRetry").apply { isDaemon = true }
    }
    private val recoveryGate = RuntimeRecoveryGate(RUNTIME_RECOVERY_MIN_INTERVAL_MS)
    private val networkHandoverProbeGate = NetworkHandoverProbeGate()
    private val networkHandoverRecovery = NetworkHandoverRecovery()
    private val recoveryCancellationGeneration = AtomicLong(0L)
    private val foregroundNotification = MeowForegroundNotification(
        service = service,
        notificationId = NOTIFICATION_ID,
    )

    @Volatile
    private var commandServer: CommandServer? = null
    private val statusSamplingLock = Any()

    private fun syncStatusSampling() {
        val setter = setStatusSamplingPaused ?: return
        synchronized(statusSamplingLock) {
            val server = commandServer ?: return
            val paused = !SingboxController.hasVisibleFlutterUi() &&
                !foregroundNotification.requiresTrafficSamples() && !RuntimeMeasurement.isRunning
            runCatching { setter.invoke(server, paused) }.onFailure {
                MeowDiagnostics.log(TAG, "status sampling update failed", it)
            }
        }
    }

    // Written on the service executor; other service instances read it to
    // prevent a new Android Service from replacing a still-closing runtime.
    @Volatile
    private var nativeCloseTask: NativeServiceCloseTask? = null

    @Volatile
    private var receiverRegistered = false

    @Volatile
    private var serviceGeneration = 0L

    private data class StartRequest(val token: Long, val startsRuntime: Boolean)

    private val startRequest = AtomicReference(StartRequest(0L, startsRuntime = false))
    private val foregroundStatusLock = Any()
    private val terminalForceStopScheduled = AtomicBoolean(false)
    @Volatile
    private var terminalForceStopRunnable: Runnable? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    @Volatile
    private var pendingStartRetry: ScheduledFuture<*>? = null

    @Volatile
    private var pendingNetworkHandoverProbe: ScheduledFuture<*>? = null

    @Volatile
    private var destroyed = false

    @Volatile
    private var runningConfigHash: String? = null
    private var networkServerProfile: NetworkServerProfile? = null
    @Volatile private var upstreamSocketBinder: VpnUpstreamSocketBinder? = null
    private var startupSelectionCache: java.io.File? = null
    private var lastServerNetwork: ServerNetworkSnapshot? = null
    private var lastNetworkSelection: Pair<String, String>? = null
    private var networkSelectionWasManual = false
    private var networkSelectionNeedsReconcile = false
    // Written on the service executor and read by the recovery dispatcher.
    @Volatile private var networkSelectionRetryNeeded = false
    private var pendingNetworkSelectionRetry: Pair<Long, ScheduledFuture<*>>? = null
    private var networkSelectionAttempt = 0L
    private var automaticSelectionRuntime = 0L
    private var tileStartedRuntime = false
    @Volatile private var runtimeStarting = false
    @Volatile private var screenOffAt: Long? = null
    @Volatile private var deviceWasIdle = false

    init {
        activeServices += this
    }

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.action) {
                PowerManager.ACTION_DEVICE_IDLE_MODE_CHANGED -> updateDeviceIdleMode()
                Intent.ACTION_SCREEN_OFF -> {
                    screenOffAt = SystemClock.elapsedRealtime()
                    foregroundNotification.setScreenInteractive(false)
                    syncProfileScreenState()
                    syncStatusSampling()
                }
                Intent.ACTION_SCREEN_ON -> onScreenOn()
                Intent.ACTION_USER_PRESENT -> requestRuntimeRecovery("user_present")
            }
        }
    }

    fun onStartCommand(intent: Intent?, startId: Int): Int {
        val action = intent?.action
        MeowDiagnostics.log(TAG, "onStartCommand action=$action startId=$startId")
        if (action in listOf(ACTION_START, ACTION_RESTART_CORE, ACTION_RELOAD) &&
            intent?.hasExtra(EXTRA_EXPECTED_EXTERNAL_STOP_REVISION) == true &&
            intent.getLongExtra(EXTRA_EXPECTED_EXTERNAL_STOP_REVISION, -1L) != SingboxController.externalStopRevision
        ) {
            MeowDiagnostics.log(TAG, "ignoring $action superseded by external stop")
            if (!ownsActiveRuntime()) service.stopSelfResult(startId)
            return Service.START_NOT_STICKY
        }
        if (action == null) {
            val mode = currentMode()
            if (shouldRestoreStickyStart(mode)) {
                // A service started with startForegroundService() must enter the
                // foreground before any queued native work. JNI cleanup/startup
                // can legitimately take several seconds during a VPN restart.
                val token = nextStartToken("sticky_restart", initialForegroundStatus = "Starting")
                Log.w(TAG, "restoring sticky restart mode=$mode")
                SingboxController.log(
                    "warning",
                    "sticky_restart_restore mode=$mode startId=$startId " +
                        "intent=${MeowApplication.describeRuntimeIntent()} " +
                        "serviceState=${MeowApplication.describeRecordedServiceState()}",
                )
                submitServiceTask("sticky_restart") {
                    startInternal("sticky_restart", token, requireRuntimeIntent = true)
                }
                return Service.START_STICKY
            }
            Log.w(TAG, "ignoring sticky restart without fresh runtime intent")
            MeowDiagnostics.log(
                TAG,
                "ignoring sticky restart without fresh runtime intent mode=$mode " +
                    "intent=${MeowApplication.describeRuntimeIntent()}",
            )
            submitServiceTask("sticky_null_intent") {
                stopInternal("sticky_null_intent", startId = startId)
            }
            return Service.START_NOT_STICKY
        }
        var sticky = false
        when (action) {
            VpnService.SERVICE_INTERFACE -> {
                if (service !is MeowVpnService ||
                    VpnService.prepare(service) != null ||
                    MeowApplication.configFile.length() == 0L
                ) {
                    MeowDiagnostics.log(TAG, "ignoring system VPN start without permission or saved config")
                    if (!ownsActiveRuntime()) service.stopSelfResult(startId)
                    return Service.START_NOT_STICKY
                }
                val token = nextStartToken("always_on_vpn", initialForegroundStatus = "Starting")
                submitServiceTask("always_on_vpn") { startInternal("always_on_vpn", token) }
                sticky = true
            }
            ACTION_START -> {
                val scheduledRestart = intent.getBooleanExtra(EXTRA_SCHEDULED_RESTART, false)
                if (scheduledRestart && (ownsActiveRuntime() || hasPendingStart())) {
                    MeowDiagnostics.log(TAG, "scheduled restart skipped for an active or starting VPN")
                    return Service.START_STICKY
                }
                if (scheduledRestart && !shouldRestoreStickyStart(currentMode())) {
                    MeowDiagnostics.log(TAG, "ignoring scheduled restart without fresh runtime intent")
                    if (!ownsActiveRuntime()) service.stopSelfResult(startId)
                    return Service.START_NOT_STICKY
                }
                if (!scheduledRestart) {
                    tileStartedRuntime = intent.getBooleanExtra(EXTRA_TILE_START, false)
                }
                val token = nextStartToken("action_start", initialForegroundStatus = "Starting")
                sticky = true
                submitServiceTask("action_start") {
                    startInternal("action_start", token, requireRuntimeIntent = scheduledRestart)
                }
            }
            ACTION_STOP -> {
                val reason = intent.getStringExtra(EXTRA_STOP_REASON)?.takeIf { it.isNotBlank() }
                    ?: "unspecified"
                MeowApplication.clearRuntimeIntent()
                cancelPendingNetworkHandoverProbe("action_stop:$reason")
                publishStopRequest("action_stop:$reason", forceForeground = true)
                submitServiceTask("action_stop:$reason") {
                    stopInternal("action_stop:$reason", startId = startId)
                }
            }
            MeowForegroundNotification.ACTION_REFRESH_LATENCY -> {
                val accepted = foregroundNotification.requestManualLatencyRefresh()
                MeowDiagnostics.log(
                    TAG,
                    "notification_latency_refresh accepted=$accepted running=${SingboxController.running}",
                )
                return Service.START_STICKY
            }
            ACTION_RESTART_CORE -> {
                val token = nextStartToken("action_restart_core", initialForegroundStatus = "Restarting")
                sticky = true
                submitServiceTask("action_restart_core") {
                    restartCoreInternal("action_restart_core", token)
                }
            }
            ACTION_RELOAD -> {
                val token = nextStartToken("action_reload", initialForegroundStatus = "Reloading")
                sticky = true
                submitServiceTask("action_reload") { startOrReloadInternal(token) }
            }
            else -> {
                Log.w(TAG, "ignoring unknown action=$action")
                MeowDiagnostics.log(TAG, "ignoring unknown action=$action")
                submitServiceTask("unknown_action") {
                    stopInternal("unknown_action", startId = startId)
                }
                return Service.START_NOT_STICKY
            }
        }
        return if (sticky) Service.START_STICKY else Service.START_NOT_STICKY
    }

    fun onDestroy(preserveRuntimeIntent: Boolean = false) {
        if (destroyed) {
            return
        }
        destroyed = true
        MeowDiagnostics.log(TAG, "onDestroy")
        // Keep native ownership visible until closeService really finishes.
        startRequest.set(StartRequest(Long.MIN_VALUE, startsRuntime = false))
        MeowQuickSettingsTileService.requestRefresh(service)
        cancelPendingStartRetry("service_onDestroy")
        cancelPendingNetworkHandoverProbe("service_onDestroy")
        cancelPendingTerminalForceStop("service_onDestroy")
        retryExecutor.shutdownNow()
        recoveryGate.reset()
        submitServiceTask("service_onDestroy", allowAfterDestroy = true) {
            stopInternal(
                "service_onDestroy",
                stopSelf = false,
                cancelStarts = false,
                preserveRuntimeIntent = preserveRuntimeIntent,
            )
        }
    }

    fun requestStop(source: String) {
        cancelPendingNetworkHandoverProbe("request_stop:$source")
        publishStopRequest("request_stop:$source")
        submitServiceTask("requestStop:$source") { stopInternal(source) }
    }

    private fun publishStopRequest(source: String, forceForeground: Boolean = false) {
        synchronized(foregroundStatusLock) {
            val ownsRuntime = ownsActiveRuntime()
            val pendingStart = hasPendingStart()
            if (ownsRuntime) {
                cancelStartRequests(source)
            } else if (pendingStart) {
                // Invalidate only this service until it has acquired a global
                // runtime generation. A different service may own the core.
                startRequest.set(StartRequest(Long.MIN_VALUE, startsRuntime = false))
                cancelPendingStartRetry(source)
            }
            if (forceForeground || ownsRuntime || pendingStart) {
                runCatching { showForeground("Stopping") }.onFailure {
                    MeowDiagnostics.log(TAG, "unable to publish stopping status source=$source", it)
                }
            }
        }
    }

    internal fun hasPendingStart(): Boolean {
        val request = startRequest.get()
        return request.startsRuntime && startTokenCurrent(request.token)
    }

    internal fun vpnTaskRemovalAction(vpnRequested: Boolean): VpnTaskRemovalAction =
        VpnServiceLifecyclePolicy.taskRemovalAction(
            runtimeRunning = SingboxController.running,
            activeRuntimeOwner = ownsActiveRuntime(RuntimeServiceModeResolver.VPN),
            startRequested = hasPendingStart(),
            vpnRequested = vpnRequested,
        )

    private fun syncProfileScreenState() {
        submitServiceTask("profile_screen_state") {
            if (!destroyed && nativeCloseTask == null) {
                commandServer?.let { publishProfileScreenState(it) }
            }
        }
    }

    private fun publishProfileScreenState(server: CommandServer) {
        runCatching {
            val power = service.getSystemService(Context.POWER_SERVICE) as PowerManager
            server.recordScreenState(power.isInteractive)
        }.onFailure { MeowDiagnostics.log(TAG, "profile screen state update failed", it) }
    }

    private fun onScreenOn() {
        foregroundNotification.setScreenInteractive(true)
        syncProfileScreenState()
        val now = SystemClock.elapsedRealtime()
        val offAt = screenOffAt
        screenOffAt = null
        val probeAfterIdle = deviceWasIdle || (offAt != null && now - offAt >= MIN_SCREEN_OFF_BEFORE_PROBE_MS)
        deviceWasIdle = false
        requestRuntimeRecovery("screen_on", wakeAt = now.takeIf { probeAfterIdle })
        syncStatusSampling()
    }

    fun requestRuntimeRecovery(source: String, wakeAt: Long? = null) {
        val server = commandServer
        val ownsRuntime = ownsActiveRuntime()
        if (destroyed || !SingboxController.running || !ownsRuntime || server == null || nativeCloseTask != null) {
            MeowDiagnostics.log(
                TAG,
                "runtime recovery skipped source=$source destroyed=$destroyed " +
                    "running=${SingboxController.running} owner=$ownsRuntime server=${server != null}",
            )
            return
        }
        val context = networkRecoveryContext()
        val now = SystemClock.elapsedRealtime()
        val handover = isNetworkHandoverRecoverySource(source)
        val wakeProbe = wakeAt?.takeIf { currentMode() == RuntimeServiceModeResolver.VPN }
        val canRetryPolicy = handover || source == "screen_on" || source == "device_idle_exit"
        if (!recoveryGate.tryAcquire(now, context.network, networkChange = handover) && wakeProbe == null) {
            MeowDiagnostics.log(TAG, "runtime recovery coalesced source=$source")
            if (canRetryPolicy) {
                submitServiceTask("network_server_handover") {
                    if (handover || networkSelectionRetryNeeded) {
                        applyNetworkServerSelection(expectedNetwork = context.network)
                    }
                }
            }
            return
        }
        MeowDiagnostics.log(
            TAG,
            "runtime recovery requested source=$source " +
                "current=${MeowDefaultNetworkMonitor.describeCurrentState()}",
        )

        // Re-apply Android's physical upstream immediately. This path remains
        // owned by the foreground service and therefore does not depend on a
        // Flutter Activity or command-event subscription being attached.
        MeowDefaultNetworkMonitor.start()

        // Serialize native recovery with reload/close, not with the Activity.
        submitServiceTask("runtime_recovery:$source") {
            val recovery = context.copy(selection = foregroundNotification.currentSelectionEpoch)
            if (!networkRecoveryCurrent(recovery, server) ||
                !MeowDefaultNetworkMonitor.currentInterfaceState().available
            ) return@submitServiceTask
            runCatching {
                if (handover) {
                    networkHandoverRecovery.resetIfChanged(recovery, networkRecoveryContext()) {
                        server.resetNetwork()
                        MeowDiagnostics.log(TAG, "runtime recovery transports reset source=$source context=$recovery")
                    }
                }
                server.wake()
                MeowDiagnostics.log(TAG, "runtime recovery wake completed source=$source")
                MeowDefaultNetworkMonitor.reassertDefaultInterface("runtime_recovery_after_wake:$source")
            }.onFailure { error ->
                MeowDiagnostics.log(TAG, "runtime recovery failed source=$source", error)
                SingboxController.log("error", "runtime recovery failed source=$source error=${error.message}")
            }
            if (handover || (canRetryPolicy && networkSelectionRetryNeeded)) {
                applyNetworkServerSelection(expectedNetwork = recovery.network)
            }
            val probe = recovery.copy(selection = foregroundNotification.currentSelectionEpoch)
            if (handover || wakeProbe != null) scheduleRecoveryProbe(source, probe, server, wakeProbe)
        }
    }

    private fun canSelectVpnOutbound(runtime: Long): Boolean {
        val request = startRequest.get()
        return request.startsRuntime && startTokenCurrent(request.token) &&
            nativeCloseTask == null && runtime > 0L && runtime == serviceGeneration &&
            SingboxController.running && ownsActiveRuntime(RuntimeServiceModeResolver.VPN) &&
            MeowApplication.isRuntimeIntentFresh(RuntimeServiceModeResolver.VPN)
    }

    private fun selectVpnOutbound(
        runtime: Long,
        tag: String,
        manualProfileId: String?,
        requestedNetwork: ServerNetworkSnapshot?,
    ) {
        check(canSelectVpnOutbound(runtime)) { "stale runtime before selecting outbound" }
        if (manualProfileId == null && automaticSelectionRuntime == runtime) return
        val profile = networkServerProfile
        check(manualProfileId == null || profile == null || profile.id == manualProfileId) {
            "active subscription changed before selecting outbound"
        }
        // The tap still applies if the network moved. Only persistence is
        // tied to the network where the user made the choice.
        SingboxController.selectOutboundOnServiceLane("select", tag)
        check(canSelectVpnOutbound(runtime)) { "stale runtime after selecting outbound" }
        if (manualProfileId == null) return
        val appliedNetwork = MeowDefaultNetworkMonitor.serverNetworkSnapshot()
        val movedToAnotherNetwork = requestedNetwork != null && !requestedNetwork.sameConnection(appliedNetwork)
        check(SingboxController.commitVpnSelection(runtime) {
            clearNetworkSelectionRetry()
            automaticSelectionRuntime = 0L
            networkSelectionNeedsReconcile = movedToAnotherNetwork
            lastServerNetwork = if (movedToAnotherNetwork) requestedNetwork else appliedNetwork
            SingboxController.publishNetworkServerSelection(runtime, null)
            if (profile != null && profile.id == manualProfileId && tag in profile.selectableTags) {
                lastNetworkSelection = profile.id to tag
                networkSelectionWasManual = true
                if (requestedNetwork != null) {
                    MeowDefaultNetworkMonitor.whileServerNetworkCurrent(requestedNetwork) {
                        NetworkServerPreferences.remember(profile.id, tag, requestedNetwork, requestedNetwork)
                    }
                }
            }
        }) { "VPN stopped before committing selection" }
        if (movedToAnotherNetwork) applyNetworkServerSelection()
    }

    private fun applyNetworkServerSelection(
        force: Boolean = false,
        starting: Boolean = false,
        profileId: String? = null,
        onlyNetwork: ServerNetwork? = null,
        expectedNetwork: Long? = null,
        retry: Int = 0,
    ) {
        val runtime = serviceGeneration
        val profile = networkServerProfile ?: return
        if ((profileId != null && profileId != profile.id) || !canSelectVpnOutbound(runtime)) return
        val policy = NetworkServerPreferences.read(profile.id).resolveAliases(profile.selectionAliases)
        setNetworkServerSocketBinding(policy.enabled)
        val network = MeowDefaultNetworkMonitor.serverNetworkSnapshot()
        if (onlyNetwork != null && network?.network != onlyNetwork) return
        if (expectedNetwork != null && SingboxController.currentNetworkGeneration != expectedNetwork) return
        if (!policy.enabled) {
            lastServerNetwork = null
            if (!networkSelectionNeedsReconcile) {
                clearNetworkSelectionRetry()
                automaticSelectionRuntime = 0L
                SingboxController.publishNetworkServerSelection(runtime, null)
                return
            }
        }
        if (policy.enabled && network == null) {
            if (retry == 0 && pendingNetworkSelectionRetry?.first == SingboxController.currentNetworkGeneration) return
            clearNetworkSelectionRetry()
            scheduleNetworkSelectionRetry(runtime, profile.id, retry)
            return
        }
        val previous = lastServerNetwork
        val reconciling = networkSelectionNeedsReconcile
        // A different Wi-Fi may reach a server that failed on the previous one.
        // Repeated callbacks for the same committed interface need no new RPC.
        val reuseSelection = network?.canReuseSelection(previous, networkSelectionWasManual) == true
        if (!force && !starting && !reconciling && !networkSelectionRetryNeeded &&
            reuseSelection
        ) {
            if (network != null && automaticSelectionRuntime == runtime) {
                lastNetworkSelection?.takeIf { it.first == profile.id }?.let {
                    SingboxController.publishNetworkServerSelection(runtime, profile.choice(it.second), network.generation)
                }
            }
            return
        }
        clearNetworkSelectionRetry()
        val selectable = profile.selectableTags - SingboxController.networkServerExcludedTags(runtime)
        val lastTag = lastNetworkSelection?.takeIf { it.first == profile.id && it.second in selectable }?.second
        val configured = policy.target(network?.network, selectable)
        val target = when {
            reconciling -> {
                val fallback = lastTag ?: profile.defaultTag.takeIf { it in selectable }
                if (reuseSelection) fallback else configured ?: fallback
            }
            starting -> policy.startTarget(network, selectable, previous,
                lastTag.takeIf { networkSelectionWasManual })
            else -> configured
        }
        if (target == null) {
            lastServerNetwork = network
            networkSelectionWasManual = false
            networkSelectionNeedsReconcile = false
            automaticSelectionRuntime = 0L
            SingboxController.publishNetworkServerSelection(runtime, null)
            return
        }
        if (!canSelectVpnOutbound(runtime)) return
        if (MeowDefaultNetworkMonitor.serverNetworkSnapshot() != network) {
            scheduleNetworkSelectionRetry(runtime, profile.id, retry)
            return
        }
        runCatching { SingboxController.selectOutboundOnServiceLane("select", target) }
            .onSuccess {
                if (!canSelectVpnOutbound(runtime)) return@onSuccess
                if (MeowDefaultNetworkMonitor.serverNetworkSnapshot() != network) {
                    networkSelectionNeedsReconcile = true
                    scheduleNetworkSelectionRetry(runtime, profile.id, retry)
                    return@onSuccess
                }
                networkSelectionNeedsReconcile = false
                lastServerNetwork = network
                lastNetworkSelection = profile.id to target
                networkSelectionWasManual = false
                automaticSelectionRuntime = if (policy.enabled && network != null) runtime else 0L
                SingboxController.publishNetworkServerSelection(
                    runtime, profile.choice(target).takeIf { automaticSelectionRuntime == runtime },
                    network?.generation ?: SingboxController.currentNetworkGeneration,
                )
                MeowDiagnostics.log(TAG, "network server applied network=${network?.network?.key} generation=${network?.generation}")
                if (network != null) {
                    foregroundNotification.onNetworkServerSelectionChanged(target, runtime, network.generation)
                }
                MeowQuickSettingsTileService.requestRefresh(service)
            }.onFailure { error ->
                MeowDiagnostics.log(TAG, "network server selection failed retry=$retry", error)
                if (canSelectVpnOutbound(runtime)) {
                    scheduleNetworkSelectionRetry(runtime, profile.id, retry)
                }
            }
    }

    private fun clearNetworkSelectionRetry() {
        networkSelectionAttempt++
        pendingNetworkSelectionRetry?.second?.cancel(false)
        pendingNetworkSelectionRetry = null
        networkSelectionRetryNeeded = false
    }

    private fun scheduleNetworkSelectionRetry(runtime: Long, profileId: String, retry: Int) {
        networkSelectionRetryNeeded = true
        val delay = NETWORK_SERVER_RETRY_DELAYS_MS.getOrNull(retry) ?: return
        val attempt = networkSelectionAttempt
        val startToken = startRequest.get().token
        val network = SingboxController.currentNetworkGeneration
        val scheduled = scheduleRetry("network_server_selection_retry", task = {
            submitServiceTask("network_server_selection_retry") {
                if (attempt != networkSelectionAttempt) return@submitServiceTask
                pendingNetworkSelectionRetry = null
                if (startTokenCurrent(startToken) && canSelectVpnOutbound(runtime)) {
                    applyNetworkServerSelection(
                        profileId = profileId,
                        expectedNetwork = network,
                        retry = retry + 1,
                    )
                }
            }
        }, delayMillis = delay)
        pendingNetworkSelectionRetry = scheduled?.let { network to it }
    }

    private fun setNetworkServerSocketBinding(enabled: Boolean) {
        upstreamSocketBinder?.enabled = enabled
        if (!enabled) MeowDefaultNetworkMonitor.clearWifiFailover()
    }

    private fun startupServerTag(profile: NetworkServerProfile, policy: NetworkServerPolicy, network: ServerNetworkSnapshot?): String? {
        val sameProfile = networkServerProfile?.id == profile.id
        val manualTag = lastNetworkSelection?.second.takeIf { sameProfile && networkSelectionWasManual }
        return policy.startTarget(network, profile.selectableTags, lastServerNetwork.takeIf { sameProfile }, manualTag)
    }

    private fun prepareStartupSelectionCache(): String {
        // libbox currently restores its saved selection before reading "default".
        // Alternate two private files so a reload never clears the open cache.
        val first = service.cacheDir.resolve("vpn-selection-a.db")
        val cache = if (startupSelectionCache == first) service.cacheDir.resolve("vpn-selection-b.db") else first
        check(!cache.exists() || cache.delete()) { "Could not reset the startup selector cache" }
        startupSelectionCache = cache
        return cache.absolutePath
    }

    private fun applyStartupNetworkServer(
        token: Long,
        profile: NetworkServerProfile,
        policy: NetworkServerPolicy,
        network: ServerNetworkSnapshot,
    ): Pair<ServerNetworkSnapshot, String>? {
        val target = startupServerTag(profile, policy, network) ?: return null
        SingboxController.selectOutboundOnServiceLane("select", target)
        check(startTokenCurrent(token) && MeowDefaultNetworkMonitor.serverNetworkSnapshot() == network) {
            "Network changed while selecting the startup server"
        }
        return network to target
    }

    private fun networkRecoveryContext() = NetworkRecoveryContext(
        serviceGeneration, SingboxController.currentNetworkGeneration, SingboxController.externalStopRevision,
        foregroundNotification.currentSelectionEpoch, startRequest.get().token, recoveryCancellationGeneration.get(),
    )

    private fun networkRecoveryCurrent(context: NetworkRecoveryContext, server: CommandServer): Boolean =
        !destroyed && nativeCloseTask == null && commandServer === server && SingboxController.running && ownsActiveRuntime() &&
            startTokenCurrent(context.startToken) && context.matches(networkRecoveryContext())

    override fun getSystemProxyStatus(): SystemProxyStatus =
        SystemProxyStatus().apply {
            available = false
            enabled = false
        }

    override fun serviceReload() {
        val token = nextStartToken("handler_serviceReload")
        submitServiceTask("handler_serviceReload") { startOrReloadInternal(token) }
    }

    override fun serviceStop() {
        MeowDiagnostics.log(TAG, "serviceStop requested by libbox/platform")
        cancelPendingNetworkHandoverProbe("handler_serviceStop")
        if (ownsActiveRuntime()) cancelStartRequests("handler_serviceStop")
        submitServiceTask("handler_serviceStop") { stopInternal("handler_serviceStop") }
    }

    override fun setSystemProxyEnabled(isEnabled: Boolean) = Unit

    override fun connectSSHAgent(): Int {
        throw UnsupportedOperationException("SSH agent forwarding is not supported on Android")
    }

    override fun triggerNativeCrash() {
        MeowDiagnostics.log(TAG, "native crash request ignored in production Android service")
    }

    override fun writeDebugMessage(message: String?) {
        SingboxController.log("debug", message ?: "")
    }

    private fun currentMode(): String = when (service) {
        is MeowVpnService -> RuntimeServiceModeResolver.VPN
        is MeowProbeService -> RuntimeServiceModeResolver.PROBE
        else -> RuntimeServiceModeResolver.PROXY
    }

    private fun ownsActiveRuntime(mode: String? = null): Boolean {
        if (mode != null && mode.isNotBlank() && currentMode() != mode) {
            return false
        }
        val generation = serviceGeneration
        return commandServer != null &&
            (nativeCloseTask != null ||
                (generation != 0L && generation == SingboxController.activeRuntimeGeneration))
    }

    private fun sha256(text: String): String {
        val digest = MessageDigest.getInstance("SHA-256")
        val bytes = digest.digest(text.toByteArray(Charsets.UTF_8))
        return bytes.joinToString("") { "%02x".format(it) }
    }

    private fun currentConfigHash(): String? =
        runCatching { sha256(MeowApplication.configFile.readText()) }.getOrNull()

    private fun shouldRestoreStickyStart(mode: String): Boolean =
        MeowApplication.isRuntimeIntentFresh(mode) &&
            MeowApplication.configFile.exists() &&
            MeowApplication.configFile.length() > 0L

    private fun nextStartToken(reason: String, initialForegroundStatus: String? = null): Long {
        synchronized(foregroundStatusLock) {
            if (destroyed) {
                MeowDiagnostics.log(TAG, "start token ignored after destroy reason=$reason")
                return Long.MIN_VALUE
            }
            val token = SingboxController.nextStartToken("${service.javaClass.simpleName}:$reason")
            startRequest.set(StartRequest(token, startsRuntime = true))
            MeowQuickSettingsTileService.requestRefresh(service)
            // onStartCommand must promote the service even if another
            // service invalidates this token before the startup task runs.
            if (initialForegroundStatus != null) showForeground(initialForegroundStatus)
            return token
        }
    }

    private fun cancelStartRequests(reason: String): Long {
        val token = SingboxController.cancelStartTokens("${service.javaClass.simpleName}:$reason")
        startRequest.set(StartRequest(token, startsRuntime = false))
        cancelPendingStartRetry(reason)
        return token
    }

    private fun startTokenCurrent(token: Long): Boolean =
        !destroyed &&
            startRequest.get().let { it.startsRuntime && it.token == token } &&
            SingboxController.isStartTokenCurrent(token)

    private fun hasNewerStartRequest(token: Long): Boolean {
        val current = startRequest.get()
        return current.startsRuntime && current.token > token && startTokenCurrent(current.token)
    }

    private fun cancelPendingStartRetry(reason: String) {
        val pending = pendingStartRetry ?: return
        pendingStartRetry = null
        if (pending.cancel(false)) {
            SingboxController.log(
                "info",
                "service_start_retry_cancelled reason=$reason service=${service.javaClass.simpleName}",
            )
        }
    }

    @Synchronized
    private fun scheduleRecoveryProbe(
        source: String,
        context: NetworkRecoveryContext,
        server: CommandServer,
        wakeAt: Long?,
        retry: Boolean = false,
    ) {
        val current = networkRecoveryContext()
        if (!networkRecoveryCurrent(context.copy(selection = current.selection), server) ||
            !networkHandoverRecovery.takeProbe(context, current.copy(selection = context.selection), retry, wakeAt)
        ) return
        val token = networkHandoverProbeGate.replace()
        pendingNetworkHandoverProbe?.cancel(false)
        pendingNetworkHandoverProbe = scheduleRetry(
            "network_recovery_probe:$source",
            task = probe@{
                val probeContext = synchronized(this) {
                    if (!networkHandoverProbeGate.isCurrent(token)) return@probe
                    pendingNetworkHandoverProbe = null
                    // Selection may settle after the Wi-Fi/mobile policy request.
                    // Use the current group while still fencing the runtime and network.
                    val selected = context.copy(selection = foregroundNotification.currentSelectionEpoch)
                    if (!networkRecoveryCurrent(selected, server)) return@probe
                    selected
                }
                if (networkSelectionRetryNeeded || !MeowDefaultNetworkMonitor.currentInterfaceState().available ||
                    (wakeAt != null && !MeowDefaultNetworkMonitor.isUpstreamReadyForRecovery())
                ) {
                    onRecoveryProbeResult(source, context, server, token, wakeAt, retry,
                        NetworkHandoverProbeOutcome.INCONCLUSIVE)
                    return@probe
                }
                val isCurrent = {
                    networkHandoverProbeGate.isCurrent(token) &&
                        networkRecoveryCurrent(probeContext.copy(selection = foregroundNotification.currentSelectionEpoch), server)
                }
                if (!isCurrent()) return@probe
                val accepted = foregroundNotification.requestRecoveryProbeWhenReady(
                    probeContext.runtime, probeContext.network,
                    isCurrent = {
                        isCurrent() && !networkSelectionRetryNeeded && MeowDefaultNetworkMonitor.currentInterfaceState().available
                    },
                ) { outcome ->
                    if (isCurrent()) {
                        onRecoveryProbeResult(source, context, server, token, wakeAt, retry, outcome)
                    }
                }
                if (!accepted && isCurrent()) {
                    onRecoveryProbeResult(source, context, server, token, wakeAt, retry,
                        NetworkHandoverProbeOutcome.INCONCLUSIVE)
                }
            },
            delayMillis = when {
                retry -> NETWORK_HANDOVER_PROBE_RETRY_DELAY_MS
                isNetworkHandoverRecoverySource(source) -> 0L
                else -> WAKE_PROBE_DELAY_MS
            },
        )
        if (pendingNetworkHandoverProbe == null) networkHandoverProbeGate.invalidate()
    }

    @Synchronized
    private fun onRecoveryProbeResult(
        source: String,
        context: NetworkRecoveryContext,
        server: CommandServer,
        token: Long,
        wakeAt: Long?,
        retry: Boolean,
        outcome: NetworkHandoverProbeOutcome,
    ) {
        if (!networkHandoverProbeGate.tryConsume(token) ||
            !networkRecoveryCurrent(context.copy(selection = foregroundNotification.currentSelectionEpoch), server)
        ) return
        MeowDiagnostics.log(TAG, "network recovery probe result=$outcome source=$source context=$context")
        if (outcome == NetworkHandoverProbeOutcome.HEALTHY) return
        if (wakeAt != null && !retry && outcome == NetworkHandoverProbeOutcome.UNHEALTHY) {
            val selected = context.copy(selection = foregroundNotification.currentSelectionEpoch)
            val queued = submitServiceTask("runtime_recovery_reset_after_wake") {
                if (!networkRecoveryCurrent(selected, server)) return@submitServiceTask
                if (MeowDefaultNetworkMonitor.currentInterfaceState().available) {
                    runCatching {
                        networkHandoverRecovery.resetAfterWakeFailure(
                            selected, networkRecoveryContext(), wakeAt, retry, outcome,
                        ) {
                            server.resetNetwork()
                            server.wake()
                            MeowDefaultNetworkMonitor.reassertDefaultInterface("runtime_recovery_after_wake_reset")
                            MeowDiagnostics.log(TAG, "runtime recovery transports reset after failed wake probe context=$selected")
                        }
                    }.onFailure { error ->
                        MeowDiagnostics.log(TAG, "runtime recovery wake reset failed", error)
                    }
                }
                scheduleRecoveryProbe(source, context, server, wakeAt, retry = true)
            }
            if (queued) return
        }
        if (outcome == NetworkHandoverProbeOutcome.UNHEALTHY && upstreamSocketBinder?.enabled == true) {
            scheduleRetry("wifi_upstream_fallback", task = {
                val canApply = {
                    upstreamSocketBinder?.enabled == true &&
                        networkRecoveryCurrent(context.copy(selection = foregroundNotification.currentSelectionEpoch), server)
                }
                // The handover ping can run as soon as the route is bound. Require
                // confirmed upstream access before using its failure to switch networks.
                if (canApply() && MeowDefaultNetworkMonitor.isUpstreamReadyForRecovery()) {
                    MeowDefaultNetworkMonitor.tryWifiFailover(context.network, canApply)
                }
            }, delayMillis = 0)
        }
        if (!retry) {
            scheduleRecoveryProbe(source, context, server, wakeAt, retry = true)
        }
    }

    @Synchronized
    private fun cancelPendingNetworkHandoverProbe(reason: String) {
        recoveryCancellationGeneration.incrementAndGet()
        networkHandoverProbeGate.invalidate()
        val pending = pendingNetworkHandoverProbe ?: return
        pendingNetworkHandoverProbe = null
        if (pending.cancel(false)) {
            MeowDiagnostics.log(TAG, "network handover probe cancelled reason=$reason")
        }
    }

    @Synchronized
    private fun cancelPendingTerminalForceStop(reason: String) {
        val runnable = terminalForceStopRunnable
        if (runnable != null) {
            mainHandler.removeCallbacks(runnable)
            terminalForceStopRunnable = null
        }
        if (terminalForceStopScheduled.getAndSet(false)) {
            MeowDiagnostics.log(TAG, "terminal force stop cancelled reason=$reason")
        }
    }

    private fun submitServiceTask(
        source: String,
        allowAfterDestroy: Boolean = false,
        task: () -> Unit,
    ): Boolean {
        if (destroyed && !allowAfterDestroy) {
            MeowDiagnostics.log(TAG, "service task ignored after destroy source=$source")
            return false
        }
        return try {
            executor.execute(task)
            true
        } catch (error: RejectedExecutionException) {
            MeowDiagnostics.log(TAG, "service task rejected source=$source", error)
            false
        }
    }

    private fun scheduleRetry(
        source: String,
        task: () -> Unit,
        delayMillis: Long,
    ): ScheduledFuture<*>? {
        if (destroyed) {
            return null
        }
        return try {
            retryExecutor.schedule(task, delayMillis, TimeUnit.MILLISECONDS)
        } catch (error: RejectedExecutionException) {
            MeowDiagnostics.log(TAG, "retry task rejected source=$source", error)
            null
        }
    }

    private fun startInternal(
        source: String,
        token: Long,
        requireRuntimeIntent: Boolean = false,
        closingAttempt: Int = 0,
    ) {
        if (!startTokenCurrent(token)) {
            MeowDiagnostics.log(TAG, "start ignored for stale token=$token source=$source")
            return
        }
        val mode = currentMode()
        if (requireRuntimeIntent && !shouldRestoreStickyStart(mode)) {
            MeowDiagnostics.log(TAG, "scheduled restart ignored after runtime intent cleared source=$source")
            if (!ownsActiveRuntime()) service.stopSelf()
            return
        }
        val waitingForDestroyedService = requireRuntimeIntent && activeServices.any {
            it !== this && it.destroyed && it.currentMode() == mode
        }
        if (hasClosingRuntime() || waitingForDestroyedService) {
            if (nativeCloseTask?.hasDeferredRestart == true) {
                restartCoreInternal(source, token, requireRuntimeIntent = requireRuntimeIntent)
            } else if (requireRuntimeIntent && closingAttempt < RECOVERY_CLOSE_MAX_RETRIES) {
                pendingStartRetry = scheduleRetry("wait_for_previous_runtime", task = {
                    submitServiceTask("wait_for_previous_runtime") {
                        startInternal(source, token, requireRuntimeIntent = true, closingAttempt = closingAttempt + 1)
                    }
                }, delayMillis = RECOVERY_CLOSE_RETRY_DELAY_MS)
            } else {
                MeowDiagnostics.log(TAG, "start blocked by unconfirmed native stop source=$source")
                if (requireRuntimeIntent && !ownsActiveRuntime()) service.stopSelf()
            }
            return
        }
        if (!SingboxController.writeIntentForStartToken(token, mode, source)) return
        val alreadyRunning =
            SingboxController.running && SingboxController.serviceMode == mode && commandServer != null
        if (alreadyRunning) {
            if (PersistentDnsCache.isClearPending(MeowApplication.singboxWorkingDirectory)) {
                MeowDiagnostics.log(TAG, "startInternal forcing core restart for pending DNS cache clear")
                restartCoreInternal("pending_dns_cache_clear:$source", token)
                return
            }
            val configHash = currentConfigHash()
            if (configHash != null && runningConfigHash != null && configHash != runningConfigHash) {
                Log.i(
                    TAG,
                    "startInternal reloading source=$source mode=$mode configHash=$configHash runningConfigHash=$runningConfigHash",
                )
                MeowDiagnostics.log(
                    TAG,
                    "startInternal reload requested source=$source mode=$mode configHash=$configHash runningConfigHash=$runningConfigHash",
                )
                startOrReloadInternal(token)
                return
            }
            Log.i(TAG, "startInternal ignored source=$source already running mode=$mode")
            MeowDiagnostics.log(
                TAG,
                "startInternal ignored source=$source already running mode=$mode " +
                    "current=${MeowDefaultNetworkMonitor.describeCurrentState()}",
            )
            registerRuntimeReceiver()
            MeowDefaultNetworkMonitor.start()
            requestRuntimeRecovery("existing_runtime:$source")
            // ACTION_START cleared the notification's runtime even though the
            // unchanged config lets us keep the existing command server.
            publishNetworkForeground(available = true, startToken = token)
            MeowApplication.writeServiceState(mode)
            MeowQuickSettingsTileService.requestRefresh(service)
            return
        }
        startOrReloadInternal(token)
    }

    private fun startOrReloadInternal(
        token: Long = nextStartToken("startOrReloadInternal"),
        networkWaitAttempt: Int = 0,
    ) {
        runtimeStarting = true
        try {
            startOrReloadPrepared(token, networkWaitAttempt)
        } finally {
            runtimeStarting = false
            if (startTokenCurrent(token) && ownsActiveRuntime()) {
                // A retry can complete while startup still owns this thread.
                // Publish the actual state after dropping runtimeStarting so
                // that its notification is not left at Waiting for network.
                val network = MeowDefaultNetworkMonitor.currentInterfaceState()
                onDefaultNetworkChanged(network.available, network.generation)
            }
        }
    }

    private fun startOrReloadPrepared(token: Long, networkWaitAttempt: Int) {
        if (!startTokenCurrent(token)) {
            Log.i(TAG, "startOrReloadInternal ignored stale token=$token")
            MeowDiagnostics.log(TAG, "startOrReloadInternal ignored stale token=$token")
            return
        }
        if (hasClosingRuntime()) {
            if (nativeCloseTask?.hasDeferredRestart == true) {
                restartCoreInternal("start_or_reload", token)
            } else {
                MeowDiagnostics.log(TAG, "reload blocked by unconfirmed native stop")
            }
            return
        }
        Log.i(TAG, "startOrReloadInternal begin service=${service.javaClass.simpleName}")
        cancelPendingTerminalForceStop("startOrReloadInternal")
        val mode = currentMode()
        if (!SingboxController.writeIntentForStartToken(token, mode, "start_or_reload")) return
        SingboxController.log(
            "info",
            "native_start_marker phase=begin service=${service.javaClass.simpleName} " +
                "mode=$mode token=$token attempt=$networkWaitAttempt pid=${android.os.Process.myPid()} " +
                "intent=${MeowApplication.describeRuntimeIntent()} " +
                "serviceState=${MeowApplication.describeRecordedServiceState()}",
        )
        MeowDiagnostics.log(
            TAG,
            "startOrReloadInternal begin service=${service.javaClass.simpleName} " +
                "current=${MeowDefaultNetworkMonitor.describeCurrentState()}",
        )
        try {
            SingboxController.log(
                "info",
                "native_start_marker phase=before_libbox_setup memoryLimit=${MeowApplication.memoryLimitEnabled}",
            )
            MeowApplication.ensureLibboxSetup()
            SingboxController.log("info", "native_start_marker phase=after_libbox_setup")
            showForeground("Starting", token)
            SingboxController.log("info", "native_start_marker phase=foreground_starting")
        } catch (error: Throwable) {
            Log.e(TAG, "startOrReloadInternal setup failed", error)
            MeowDiagnostics.log(TAG, "startOrReloadInternal setup failed", error)
            fail("Native service setup failed: ${error.message ?: error}")
            return
        }
        registerRuntimeReceiver()
        MeowDefaultNetworkMonitor.start()
        val hasUsableInterface = MeowDefaultNetworkMonitor.awaitUsableDefaultInterface(NETWORK_WAIT_TIMEOUT_MS)
        if (!hasUsableInterface) {
            SingboxController.log(
                "warning",
                "network_interface_starting_without_active_transport attempt=$networkWaitAttempt token=$token " +
                    "current=${MeowDefaultNetworkMonitor.describeCurrentState()}",
            )
            showForeground("Waiting for network", token)
        } else {
            SingboxController.log(
                "info",
                "network_interface_ready token=$token current=${MeowDefaultNetworkMonitor.describeCurrentState()}",
            )
        }
        if (!startTokenCurrent(token)) {
            MeowDiagnostics.log(TAG, "start cancelled after network wait token=$token")
            return
        }
        val config = runCatching { MeowApplication.configFile.readText() }.getOrElse {
            Log.e(TAG, "failed to read config", it)
            fail("Failed to read config: ${it.message}")
            return
        }
        if (config.isBlank()) {
            Log.e(TAG, "generated config is empty")
            fail("Generated config is empty")
            return
        }
        val configHash = sha256(config)
        val preparedRuntimeConfig = prepareRuntimeConfig(config)
        if (!startTokenCurrent(token)) {
            MeowDiagnostics.log(TAG, "start cancelled before command server token=$token")
            return
        }
        if (mode == RuntimeServiceModeResolver.VPN && !preparedRuntimeConfig.hasTunInbound) {
            fail("VPN configuration has no TUN inbound")
            return
        }
        val startupProfile = preparedRuntimeConfig.networkServerProfile.takeIf { mode == RuntimeServiceModeResolver.VPN }
        val startupPolicy = startupProfile?.let {
            NetworkServerPreferences.read(it.id).resolveAliases(it.selectionAliases)
        }
        try {
            val policyActive = startupPolicy?.enabled == true
            val hasNetworkTargets = startupProfile != null && startupPolicy != null &&
                ServerNetwork.entries.any { startupPolicy.target(it, startupProfile.selectableTags) != null }
            if (hasNetworkTargets && !hasUsableInterface) {
                if (networkWaitAttempt >= 4) {
                    fail("No available network for VPN server selection")
                    return
                }
                cancelPendingStartRetry("wait_for_network")
                pendingStartRetry = scheduleRetry("wait_for_network", task = {
                    submitServiceTask("wait_for_network") { startOrReloadInternal(token, networkWaitAttempt + 1) }
                }, delayMillis = 1_000L)
                return
            }
            val startupTag = if (startupProfile != null && startupPolicy != null && policyActive) {
                startupServerTag(startupProfile, startupPolicy, MeowDefaultNetworkMonitor.upstreamServerNetworkSnapshot())
            } else null
            val effectiveTag = startupTag ?: preparedRuntimeConfig.networkServerProfile?.defaultTag
            if (effectiveTag == NetworkServerProfile.REJECTED_PROFILE_TAG) {
                fail("The selected subscription profile has no compatible VPN route")
                return
            }
            val runtimeConfig = if (startupProfile == null || startupPolicy == null) {
                preparedRuntimeConfig.config
            } else {
                val binder = upstreamSocketBinder ?: VpnUpstreamSocketBinder().also { upstreamSocketBinder = it }
                setNetworkServerSocketBinding(policyActive)
                prepareNetworkServerRuntime(
                    preparedRuntimeConfig.config,
                    startupTag,
                    if (policyActive) prepareStartupSelectionCache() else null,
                    binder.path,
                )
            }
            if (commandServer == null && !clearPendingDnsCache(runtimeActive = false, source = "before_start")) {
                fail("Failed to clear persistent DNS cache")
                return
            }
            SingboxController.log(
                "info",
                "native_start_marker phase=before_command_server configChars=${preparedRuntimeConfig.config.length} " +
                    "configHash=$configHash splitMode=$mode",
            )
            val server = commandServer ?: createCommandServer()
            Log.i(TAG, "starting/reloading libbox service")
            SingboxController.log(
                "info",
                "native_start_marker phase=before_start_or_reload_service hasCommandServer=${commandServer != null}",
            )
            MeowDiagnostics.log(
                TAG,
                "starting/reloading libbox service current=${MeowDefaultNetworkMonitor.describeCurrentState()}",
            )
            val startedAt = System.currentTimeMillis()
            server.startOrReloadService(
                runtimeConfig,
                preparedRuntimeConfig.overrideOptions,
            )
            publishProfileScreenState(server)
            val elapsedMs = System.currentTimeMillis() - startedAt
            SingboxController.log(
                "info",
                "native_start_marker phase=after_start_or_reload_service " +
                    "tun_fd_ownership owner=libbox service=${service.javaClass.simpleName} " +
                    "startElapsedMs=$elapsedMs",
            )
            val interfaceApplied = MeowDefaultNetworkMonitor.reassertDefaultInterfaceAfterStart()
            if (hasUsableInterface && !interfaceApplied) {
                SingboxController.log(
                    "warning",
                    "network_interface_start_pending token=$token current=${MeowDefaultNetworkMonitor.describeCurrentState()}",
                )
            }
            // A selector can restore a cached tag from the previous transport.
            // Set it through the ready command server before announcing this runtime.
            val startupSelection = if (hasNetworkTargets && startupProfile != null && startupPolicy != null) {
                check(interfaceApplied) { "VPN interface could not confirm the startup network" }
                MeowDefaultNetworkMonitor.serverNetworkSnapshot()?.let {
                    applyStartupNetworkServer(token, startupProfile, startupPolicy, it)
                }
            } else null
            MeowApplication.writeServiceState(mode)
            Log.i(TAG, "libbox service started mode=$mode")
            MeowDiagnostics.log(
                TAG,
                "libbox service started mode=$mode current=${MeowDefaultNetworkMonitor.describeCurrentState()}",
            )
            serviceGeneration = SingboxController.markServiceStarted(
                mode,
                preparedRuntimeConfig.exclusionEligibleTags,
                startupSelection?.let { startupProfile?.choice(it.second) },
                startupSelection?.first?.generation,
            )
            clearNetworkSelectionRetry()
            if (networkServerProfile?.id != preparedRuntimeConfig.networkServerProfile?.id) {
                lastServerNetwork = null
                lastNetworkSelection = null
                networkSelectionWasManual = false
                networkSelectionNeedsReconcile = false
            }
            networkServerProfile = preparedRuntimeConfig.networkServerProfile
            if (mode == RuntimeServiceModeResolver.VPN) {
                if (startupSelection != null && startupProfile != null) {
                    networkSelectionWasManual = networkSelectionWasManual &&
                        startupSelection.first.sameConnection(lastServerNetwork) &&
                        lastNetworkSelection == (startupProfile.id to startupSelection.second)
                    lastServerNetwork = startupSelection.first
                    lastNetworkSelection = startupProfile.id to startupSelection.second
                    networkSelectionNeedsReconcile = false
                    automaticSelectionRuntime = serviceGeneration
                } else {
                    applyNetworkServerSelection(starting = true)
                }
            }
            publishNetworkForeground(hasUsableInterface && interfaceApplied, token)
            runningConfigHash = configHash
            SingboxController.log(
                "info",
                "VPN service running mode=$mode generation=$serviceGeneration hasCommandServer=${commandServer != null}",
            )
            cancelPendingStartRetry("start_success")
        } catch (error: Throwable) {
            Log.e(TAG, "startOrReloadInternal failed", error)
            MeowDiagnostics.log(TAG, "startOrReloadInternal failed", error)
            fail(error.message ?: error.toString())
        }
    }

    private fun stopInternal(
        source: String,
        stopSelf: Boolean = true,
        startId: Int? = null,
        cancelStarts: Boolean = true,
        completedRestartToken: Long? = null,
        preserveRuntimeIntent: Boolean = false,
    ) {
        nativeCloseTask?.cancelRestart()
        cancelPendingNetworkHandoverProbe("stop:$source")
        val generation = serviceGeneration
        val activeGeneration = SingboxController.activeRuntimeGeneration
        val server = commandServer
        val staleRuntimeStop = generation != 0L && generation != activeGeneration
        val ownsRuntime = generation != 0L && !staleRuntimeStop
        val hasLocalRuntime = generation != 0L || server != null
        val shouldCancelStartRequests = cancelStarts && ownsRuntime
        val shouldStopRuntimeState = ownsRuntime || (cancelStarts && !SingboxController.running)
        if (shouldCancelStartRequests) {
            cancelStartRequests("stop:$source")
        } else {
            cancelPendingStartRetry("stop:$source")
        }
        Log.i(TAG, "stopInternal source=$source service=${service.javaClass.simpleName}")
        SingboxController.log(
            "warning",
            "VPN service stop requested source=$source service=${service.javaClass.simpleName} " +
                "running=${SingboxController.running} mode=${SingboxController.serviceMode} " +
                "generation=$generation activeGeneration=$activeGeneration " +
                "hasCommandServer=${server != null} ownsRuntime=$ownsRuntime",
        )
        MeowDiagnostics.log(
            TAG,
            "stopInternal source=$source service=${service.javaClass.simpleName} " +
                "running=${SingboxController.running} mode=${SingboxController.serviceMode} " +
                "generation=$generation activeGeneration=$activeGeneration " +
                "hasCommandServer=${server != null} ownsRuntime=$ownsRuntime",
        )
        if (!hasLocalRuntime && SingboxController.running) {
            MeowDiagnostics.log(
                TAG,
                "stale empty stop ignored source=$source active=$activeGeneration",
            )
            if (stopSelf) {
                if (startId != null) {
                    service.stopSelfResult(startId)
                } else {
                    service.stopSelf()
                }
            }
            releaseDestroyedService()
            return
        }
        unregisterRuntimeReceiver()

        if (shouldStopRuntimeState) {
            MeowDefaultNetworkMonitor.stop()
        } else {
            // This stale service must not publish another notification after
            // stopForeground(), but it must not clear the active owner's
            // shared presentation state or notification ID either.
            foregroundNotification.stopPublishing()
            MeowDiagnostics.log(
                TAG,
                "network monitor stop skipped source=$source " +
                    "generation=$generation active=$activeGeneration",
            )
        }

        var nativeServiceClosed = true
        var commandServerClosed = true

        // Сначала отключаем активный CommandClient.
        if (shouldStopRuntimeState) {
            val disconnectStarted = SystemClock.elapsedRealtime()
            val clientDisconnected = SingboxController.disconnectClientBlocking(
                timeoutMs = COMMAND_CLIENT_DISCONNECT_TIMEOUT_MS,
            )
            MeowDiagnostics.log(TAG, "stop phase=command_stream source=$source " +
                "elapsedMs=${SystemClock.elapsedRealtime() - disconnectStarted} completed=$clientDisconnected")

            if (!clientDisconnected) {
                MeowDiagnostics.log(
                    TAG,
                    "command client disconnect timed out source=$source",
                )
            }

            // CommandClient is only the diagnostics/status consumer. A blocked
            // disconnect must not keep the VPN foreground notification alive
            // after the native service itself has successfully closed below.
            // closeService()/close() remain the authoritative cleanup steps.
        }

        // Затем закрываем native runtime и CommandServer.
        if (server != null) {
            nativeServiceClosed = beginNativeServiceClose(server, source).awaitClosed(NATIVE_SERVICE_CLOSE_TIMEOUT_MS)

            // CommandServer is only the local RPC/status endpoint. Once
            // closeService() has acknowledged the native VPN shutdown, a slow
            // CommandServer.close() must not keep the foreground notification
            // and Android service alive indefinitely.
            if (nativeServiceClosed) {
                commandServerClosed = runCleanupStep(
                    "close command server source=$source",
                    COMMAND_SERVER_CLOSE_TIMEOUT_MS,
                ) {
                    server.close()
                }
            }
        }

        if (!nativeServiceClosed) {
            SingboxController.log(
                "error",
                "VPN native service cleanup incomplete source=$source " +
                    "service=${service.javaClass.simpleName}",
            )
            MeowDiagnostics.log(
                TAG,
                "runtime stop not acknowledged source=$source " +
                    "generation=$generation activeGeneration=$activeGeneration " +
                    "nativeServiceClosed=false",
            )

            if (!destroyed) showForeground("Stopping")
            if (shouldStopRuntimeState) SingboxController.notifyStopWaiters(false)
            return
        }

        if (!commandServerClosed) {
            SingboxController.log(
                "warning",
                "VPN command server cleanup incomplete after native stop source=$source " +
                    "service=${service.javaClass.simpleName}",
            )
            MeowDiagnostics.log(
                TAG,
                "command server close not acknowledged after native stop source=$source " +
                    "generation=$generation activeGeneration=$activeGeneration",
            )
        }

        clearPendingDnsCache(runtimeActive = false, source = "after_stop:$source")

        commandServer = null
        runCatching { upstreamSocketBinder?.close() }
        upstreamSocketBinder = null
        startupSelectionCache = null
        nativeCloseTask = null
        runningConfigHash = null
        networkServerProfile = null
        clearNetworkSelectionRetry()
        lastServerNetwork = null
        lastNetworkSelection = null
        networkSelectionWasManual = false
        networkSelectionNeedsReconcile = false
        automaticSelectionRuntime = 0L
        serviceGeneration = 0L

        if (shouldStopRuntimeState) {
            MeowApplication.clearServiceState()
            if (!preserveRuntimeIntent &&
                (completedRestartToken == null || !hasNewerStartRequest(completedRestartToken))) {
                MeowApplication.clearRuntimeIntent()
            }
            SingboxController.markServiceStopped(generation, source)
            // Make notification shutdown terminal before stopForeground(). A
            // traffic/latency refresh already queued on the main looper must
            // not be able to publish notification 42 again after removal.
            foregroundNotification.stopAndClear()
        } else {
            MeowDiagnostics.log(
                TAG,
                "runtime state stop skipped source=$source " +
                    "generation=$generation active=$activeGeneration",
            )
        }

        SingboxController.log(
            "warning",
            "VPN service stopped source=$source " +
                "service=${service.javaClass.simpleName}",
        )

        runCatching {
            service.stopForeground(Service.STOP_FOREGROUND_REMOVE)
        }
        cancelPendingTerminalForceStop("stopInternal_complete:$source")

        if (stopSelf && (completedRestartToken == null || !hasNewerStartRequest(completedRestartToken))) {
            if (startId != null) {
                val stopped = service.stopSelfResult(startId)
                MeowDiagnostics.log(
                    TAG,
                    "stopSelfResult source=$source startId=$startId result=$stopped",
                )
            } else {
                service.stopSelf()
                MeowDiagnostics.log(TAG, "stopSelf source=$source")
            }
        }
        releaseDestroyedService()
    }

    private fun releaseDestroyedService() {
        if (destroyed && commandServer == null) {
            activeServices -= this
            executor.shutdown()
        }
    }

    private fun beginNativeServiceClose(server: CommandServer, source: String): NativeServiceCloseTask =
        nativeCloseTask ?: NativeServiceCloseTask(onTimeout = {
            if (commandServer === server) {
                runCatching {
                    val dump = Libbox.goroutineDump()
                    val limit = 128 * 1024
                    val bounded = if (dump.length <= limit) dump else
                        dump.take(limit * 3 / 4) + "\n... dump truncated ...\n" + dump.takeLast(limit / 4)
                    MeowDiagnostics.log(TAG, "native close stalled source=$source " +
                        "goroutineDumpChars=${dump.length}\n$bounded")
                }.onFailure { error ->
                    MeowDiagnostics.log(TAG, "native close goroutine dump failed source=$source", error)
                }
            }
        }) {
            val started = SystemClock.elapsedRealtime()
            try {
                server.closeService()
            } finally {
                MeowDiagnostics.log(TAG, "stop phase=native_service source=$source " +
                    "elapsedMs=${SystemClock.elapsedRealtime() - started}")
            }
        }.also { task ->
            nativeCloseTask = task
            task.start { result ->
                result.exceptionOrNull()?.let { error ->
                    MeowDiagnostics.log(TAG, "native service close failed source=$source", error)
                }
                // Stop and restart requests may have changed during the wait.
                // Only the service executor can consume the continuation.
                submitServiceTask("native_close_completed", allowAfterDestroy = true) {
                    if (nativeCloseTask !== task || commandServer !== server) return@submitServiceTask
                    if (result.isFailure) {
                        val failedRestart = task.hasDeferredRestart
                        task.cancelRestart()
                        if (failedRestart) {
                            SingboxController.log("error", "Core restart cannot continue after failed native shutdown source=$source")
                            if (!destroyed) showForeground("Stopping")
                        }
                        return@submitServiceTask
                    }
                    val restart = task.takeRestart()
                    if (restart == null) {
                        stopInternal("native_close_completed", stopSelf = !destroyed)
                    } else {
                        finishCoreRestart(restart)
                    }
                }
            }
        }

    private fun restartCoreInternal(
        source: String,
        token: Long,
        requireRuntimeIntent: Boolean = false,
        externalStopRevision: Long = SingboxController.externalStopRevision,
    ) {
        if (hasClosingRuntime(except = this)) {
            MeowDiagnostics.log(TAG, "restart blocked by another closing service source=$source")
            return
        }
        val restart = NativeRestartRequest(source, token, externalStopRevision, serviceGeneration, requireRuntimeIntent)
        if (!canResumeRestart(restart)) {
            MeowDiagnostics.log(TAG, "core restart ignored for stale token=$token source=$source")
            return
        }
        Log.i(TAG, "restartCoreInternal source=$source service=${service.javaClass.simpleName}")
        MeowDiagnostics.log(
            TAG,
            "restartCoreInternal source=$source service=${service.javaClass.simpleName} " +
                "running=${SingboxController.running} mode=${SingboxController.serviceMode} " +
                "hasCommandServer=${commandServer != null}",
        )
        val server = commandServer
        if (server == null) {
            finishCoreRestart(restart)
            return
        }
        val pending = nativeCloseTask
        if (pending != null) {
            if (pending.hasDeferredRestart) pending.deferRestart(restart)
            return
        }
        val task = beginNativeServiceClose(server, "restart:$source")
        task.deferRestart(restart)
        showForeground("Restarting", token)
        if (!task.awaitClosed(NATIVE_SERVICE_CLOSE_TIMEOUT_MS)) {
            MeowDiagnostics.log(TAG, "core restart waiting for native close completion source=$source")
        }
    }

    private fun canResumeRestart(restart: NativeRestartRequest): Boolean =
        restart.canResume(
            startTokenCurrent(restart.startToken),
            SingboxController.externalStopRevision,
            serviceGeneration,
            SingboxController.activeRuntimeGeneration,
            !restart.requireRuntimeIntent || MeowApplication.isRuntimeIntentFresh(currentMode()),
        )

    private fun finishCoreRestart(restart: NativeRestartRequest) {
        if (!canResumeRestart(restart)) {
            stopSupersededRestart(restart)
            return
        }
        val dnsReady = clearPendingDnsCache(runtimeActive = false, source = "core_restart:${restart.source}")
        if (!canResumeRestart(restart)) {
            stopSupersededRestart(restart)
            return
        }
        if (!dnsReady) {
            fail("Failed to clear persistent DNS cache")
            return
        }
        MeowDiagnostics.log(TAG, "native close complete; resuming core restart source=${restart.source}")
        nativeCloseTask = null
        runningConfigHash = null
        startOrReloadInternal(restart.startToken)
    }

    private fun stopSupersededRestart(restart: NativeRestartRequest) {
        stopInternal(
            "native_close_completed_restart_superseded",
            stopSelf = !destroyed,
            cancelStarts = false,
            completedRestartToken = restart.startToken,
        )
    }

    private fun createCommandServer(): CommandServer {
        val server = Libbox.newCommandServer(this, platformInterface)
        try {
            Log.i(TAG, "creating new command server")
            MeowDiagnostics.log(TAG, "creating new command server")
            server.start()
            commandServer = server
            syncStatusSampling()
            return server
        } catch (error: Throwable) {
            MeowDiagnostics.log(TAG, "command server start failed after allocation; closing", error)
            runCatching { server.closeService() }
            runCatching { server.close() }
            throw error
        }
    }

    private fun runCleanupStep(
        label: String,
        timeoutMs: Long,
        block: () -> Unit,
    ): Boolean {
        var failure: Throwable? = null
        val threadName = "MeowBoxCleanup-${label.take(32).replace(' ', '_')}"
        val thread = Thread(
            {
                try {
                    block()
                } catch (error: Throwable) {
                    failure = error
                }
            },
            threadName,
        ).apply {
            isDaemon = true
            start()
        }
        try {
            thread.join(timeoutMs)
        } catch (error: InterruptedException) {
            Thread.currentThread().interrupt()
            MeowDiagnostics.log(TAG, "$label interrupted during cleanup", error)
            return false
        }
        if (thread.isAlive) {
            MeowDiagnostics.log(
                TAG,
                "$label timed out after ${timeoutMs}ms; stop remains unconfirmed",
            )
            thread.interrupt()
            return false
        }
        val error = failure
        if (error != null) {
            MeowDiagnostics.log(TAG, "$label failed during cleanup", error)
            return false
        }
        return true
    }

    private fun clearPendingDnsCache(runtimeActive: Boolean, source: String): Boolean {
        val result = PersistentDnsCache.clearIfPending(
            MeowApplication.singboxWorkingDirectory,
            runtimeActive = runtimeActive,
        )
        MeowDiagnostics.log(TAG, "persistent DNS cache lifecycle source=$source result=$result")
        return result != DnsCacheClearResult.FAILED &&
            result != DnsCacheClearResult.DEFERRED_RUNTIME_ACTIVE
    }

    private fun requestTerminalForceStop(source: String) {
        if (destroyed) return
        if (!terminalForceStopScheduled.compareAndSet(false, true)) return
        MeowApplication.clearRuntimeIntent()
        cancelStartRequests("terminal_force_stop:$source")
        cancelPendingNetworkHandoverProbe("terminal_force_stop:$source")
        val runnable = Runnable {
            terminalForceStopRunnable = null
            // Never join native cleanup on the main looper, or race the normal
            // stop/restart path. Both paths wait on the same close operation.
            val submitted = submitServiceTask("terminal_force_stop:$source") {
                try {
                    if (!terminalForceStopScheduled.get() || destroyed) return@submitServiceTask
                    val shouldStop = VpnServiceLifecyclePolicy.shouldForceStopServiceAfterTimeout(
                        runtimeRunning = SingboxController.running,
                        activeRuntimeOwner = ownsActiveRuntime(),
                        freshRuntimeIntent = MeowApplication.isRuntimeIntentFresh(currentMode()),
                    )
                    if (shouldStop) stopInternal("terminal_force_stop:$source")
                } finally {
                    terminalForceStopScheduled.set(false)
                }
            }
            if (!submitted) {
                terminalForceStopScheduled.set(false)
            }
        }
        terminalForceStopRunnable = runnable
        mainHandler.postDelayed(runnable, TERMINAL_FORCE_STOP_DELAY_MS)
    }

    private fun fail(message: String) {
        Log.e(TAG, "fail: $message")
        MeowDiagnostics.log(TAG, "fail: $message")
        SingboxController.log("error", message)
        SingboxController.setRunning(false, error = message)
        stopInternal("fail")
    }

    private fun publishNetworkForeground(available: Boolean, startToken: Long) {
        if (!showForeground(if (available) "Connected" else "Waiting for network", startToken)) return
        val runtime = serviceGeneration
        val network = SingboxController.currentNetworkGeneration
        foregroundNotification.onRuntimeReady(runtime, network, tileStartedRuntime)
        SingboxController.replayNotificationGroups(runtime, network)
    }

    private fun showForeground(status: String, startToken: Long? = null): Boolean =
        synchronized(foregroundStatusLock) {
            if (destroyed || (startToken != null && !startTokenCurrent(startToken))) return@synchronized false
            val notification = foregroundNotification.buildForForeground(
                if (currentMode() == RuntimeServiceModeResolver.PROBE) {
                    if (status == "Stopping") "Остановка проверки…" else "Проверка серверов…"
                } else status,
            )
            service.startForeground(NOTIFICATION_ID, notification)
            syncStatusSampling()
            true
        }

    private data class PreparedRuntimeConfig(
        val config: String,
        val overrideOptions: OverrideOptions,
        val networkServerProfile: NetworkServerProfile? = null,
        val hasTunInbound: Boolean = false,
        val exclusionEligibleTags: Set<String>? = null,
    )

    private class ListStringIterator(
        values: List<String>,
    ) : io.nekohasekai.libbox.StringIterator {
        private val items = values.toList()
        private var index = 0

        override fun hasNext(): Boolean = index < items.size

        override fun len(): Int = items.size

        override fun next(): String = items[index++]
    }

    private fun prepareRuntimeConfig(config: String): PreparedRuntimeConfig {
        val overrideOptions = OverrideOptions()
        return runCatching {
            val root = JSONObject(config)
            val splitIncludePackages = mutableListOf<String>()
            val splitExcludePackages = mutableListOf<String>()
            val inbounds = root.optJSONArray("inbounds")
            val outbounds = root.optJSONArray("outbounds")
            val exclusionEligibleTags = mutableSetOf<String>()
            var hasTunInbound = false
            var changed = root.has(NetworkServerProfile.CONFIG_KEY) || root.has(NetworkServerProfile.LABELS_CONFIG_KEY)
            val networkServerProfile = NetworkServerProfile.removeFrom(root)
            for (index in 0 until (inbounds?.length() ?: 0)) {
                val inbound = inbounds?.optJSONObject(index) ?: continue
                if (inbound.optString("type") != "tun") {
                    continue
                }
                hasTunInbound = true
                if (migrateNativeTunStack(inbound)) changed = true
                splitIncludePackages += readPackageList(inbound.optJSONArray("include_package"))
                splitExcludePackages += readPackageList(inbound.optJSONArray("exclude_package"))
                if (inbound.has("include_package")) {
                    inbound.remove("include_package")
                    changed = true
                }
                if (inbound.has("exclude_package")) {
                    inbound.remove("exclude_package")
                    changed = true
                }
            }
            for (index in 0 until (outbounds?.length() ?: 0)) {
                val outbound = outbounds?.optJSONObject(index) ?: continue
                val type = outbound.optString("type")
                val tag = outbound.optString("tag")
                if (tag.isNotEmpty() && type !in setOf("selector", "urltest", "profile", "profile-balancer")) {
                    exclusionEligibleTags += tag
                }
                if (type == "vless" && outbound.has("packet_encoding")) {
                    val packetEncoding = outbound.opt("packet_encoding")
                    val packetEncodingValue = packetEncoding as? String
                    if (packetEncodingValue !in setOf("", "packetaddr", "xudp")) {
                        val logTag = tag.ifEmpty { "#$index" }
                        Log.w(
                            TAG,
                            "dropping invalid vless packet_encoding tag=$logTag value=$packetEncoding",
                        )
                        MeowDiagnostics.log(
                            TAG,
                            "dropping invalid vless packet_encoding tag=$logTag value=$packetEncoding",
                        )
                        outbound.remove("packet_encoding")
                        changed = true
                    }
                }
            }
            val includePackages = normalizeSplitTunnelPackageList(
                splitIncludePackages,
                service.packageName,
                allowed = true,
            )
            val excludePackages = normalizeSplitTunnelPackageList(
                splitExcludePackages,
                service.packageName,
                allowed = false,
            )
            requireRetainedIncludedPackages(splitIncludePackages, includePackages)
            requireExclusiveSplitTunnelPackages(includePackages, excludePackages)
            if (includePackages.isNotEmpty()) {
                overrideOptions.includePackage = ListStringIterator(includePackages)
            }
            if (excludePackages.isNotEmpty()) {
                overrideOptions.excludePackage = ListStringIterator(excludePackages)
            }
            if (splitIncludePackages.isNotEmpty() || splitExcludePackages.isNotEmpty()) {
                MeowDiagnostics.log(
                    TAG,
                    "split packages moved to OverrideOptions include=${includePackages.size} " +
                        "exclude=${excludePackages.size} rawInclude=${splitIncludePackages.size} " +
                        "rawExclude=${splitExcludePackages.size}",
                )
            }
            val preparedConfig = if (changed) {
                root.toString()
            } else {
                config
            }
            PreparedRuntimeConfig(
                preparedConfig,
                overrideOptions,
                networkServerProfile,
                hasTunInbound,
                exclusionEligibleTags,
            )
        }.getOrElse { error ->
            if (error is SplitTunnelConfigurationException) {
                throw error
            }
            MeowDiagnostics.log(TAG, "prepareConfig parse failed", error)
            PreparedRuntimeConfig(config, overrideOptions)
        }
    }

    private fun readPackageList(array: org.json.JSONArray?): List<String> {
        if (array == null) {
            return emptyList()
        }
        val result = mutableListOf<String>()
        for (index in 0 until array.length()) {
            val value = array.optString(index, "").trim()
            if (value.isNotEmpty()) {
                result += value
            }
        }
        return result
    }

    private fun registerRuntimeReceiver() {
        if (receiverRegistered) {
            return
        }
        val filter = IntentFilter().apply {
            addAction(PowerManager.ACTION_DEVICE_IDLE_MODE_CHANGED)
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_USER_PRESENT)
        }
        runCatching {
            val powerManager = service.getSystemService(Context.POWER_SERVICE) as PowerManager
            screenOffAt = SystemClock.elapsedRealtime().takeUnless { powerManager.isInteractive }
            foregroundNotification.setScreenInteractive(powerManager.isInteractive)
            syncStatusSampling()
            deviceWasIdle = powerManager.isDeviceIdleMode
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                service.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                @Suppress("DEPRECATION")
                service.registerReceiver(receiver, filter)
            }
            receiverRegistered = true
            MeowDiagnostics.log(TAG, "runtime receiver registered")
            updateDeviceIdleMode()
        }.onFailure {
            MeowDiagnostics.log(TAG, "runtime receiver registration failed", it)
        }
    }

    private fun unregisterRuntimeReceiver() {
        if (!receiverRegistered) {
            return
        }
        runCatching {
            service.unregisterReceiver(receiver)
            receiverRegistered = false
            MeowDiagnostics.log(TAG, "runtime receiver unregistered")
        }.onFailure {
            receiverRegistered = false
            MeowDiagnostics.log(TAG, "runtime receiver unregister failed", it)
        }
    }

    private fun updateDeviceIdleMode() {
        val powerManager = service.getSystemService(Context.POWER_SERVICE) as PowerManager
        val idle = powerManager.isDeviceIdleMode
        MeowDiagnostics.log(TAG, "device idle mode changed idle=$idle")
        if (idle) {
            deviceWasIdle = true
            SingboxController.log(
                "info",
                "Android device idle/doze entered; keeping VPN core active",
            )
            return
        }
        SingboxController.log(
            "info",
            "core wake requested by Android device idle exit",
        )
        val wakeAt = SystemClock.elapsedRealtime().takeIf { deviceWasIdle }
        deviceWasIdle = false
        if (wakeAt != null) screenOffAt = null
        requestRuntimeRecovery("device_idle_exit", wakeAt)
    }
}
