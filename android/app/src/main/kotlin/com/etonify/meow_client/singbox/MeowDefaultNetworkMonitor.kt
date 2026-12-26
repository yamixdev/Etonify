package com.etonify.meow_client.singbox


import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.util.Log
import com.etonify.meow_client.MeowApplication
import io.nekohasekai.libbox.InterfaceUpdateListener
import java.net.NetworkInterface
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong

object MeowDefaultNetworkMonitor {
    private const val TAG = "MeowDefaultNetwork"
    private const val NETWORK_CHANGE_DEBOUNCE_MS = 500L
    private const val WIFI_RECOVERY_DELAY_MS = 15_000L
    private const val WIFI_RECOVERY_MAX_DELAY_MS = 60_000L
    private val lock = Any()
    private val networkHandlerThread = HandlerThread("MeowNetworkCallback").apply { start() }
    private val networkHandler = Handler(networkHandlerThread.looper)
    private val notifyExecutor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "MeowNetworkNotify").apply { isDaemon = true }
    }
    private val heartbeatExecutor = Executors.newSingleThreadScheduledExecutor { runnable ->
        Thread(runnable, "MeowNetworkHeartbeat").apply { isDaemon = true }
    }
    private val interfaceUpdateGate = InterfaceUpdateGate()
    private val notifyDebounceGeneration = AtomicLong(0L)
    private val networkInterfaceGeneration = AtomicLong(0L)
    private val request = NetworkRequest.Builder()
        .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_RESTRICTED)
        .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
        .build()

    private var started = false
    private var currentNetwork: Network? = null
    private var listener: InterfaceUpdateListener? = null
    private var appliedInterfaceKey: String? = null
    private var committedPhysicalKey: String? = null
    private var committedServerNetwork: Pair<Network, ServerNetworkSnapshot>? = null
    private var wifiFailover: Pair<Network, Network>? = null
    private var wifiRecoveryFuture: ScheduledFuture<*>? = null
    private var wifiFailoverProbeGeneration: Long? = null
    private var selectedNetworkLossSerial = 0L
    private var heartbeatFuture: ScheduledFuture<*>? = null
    private var pendingNotifyRunnable: Runnable? = null
    private var interfaceRetryFuture: ScheduledFuture<*>? = null
    private val interfaceRetryDelaysMillis = longArrayOf(250, 500, 1_000, 2_000, 4_000, 8_000)

    private data class NetworkCandidate(
        val network: Network,
        val capabilities: NetworkCapabilities,
        val isActive: Boolean,
        val isValidated: Boolean,
        val score: Int,
    )

    data class InterfaceState(
        val available: Boolean,
        val interfaceName: String,
        val interfaceIndex: Int,
        val generation: Long,
        val reason: String,
        val updatedAtMillis: Long,
    )

    private val callback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) {
            Log.i(TAG, "onAvailable network=$network")
            MeowDiagnostics.log(TAG, "onAvailable ${describeNetwork(network)}")
            updateNetwork(network)
        }

        override fun onCapabilitiesChanged(network: Network, networkCapabilities: NetworkCapabilities) {
            Log.i(
                TAG,
                "onCapabilitiesChanged network=$network transports=${describeTransports(networkCapabilities)}",
            )
            MeowDiagnostics.log(
                TAG,
                "onCapabilitiesChanged ${describeNetwork(network, networkCapabilities)}",
            )
            updateNetwork(network)
        }

        override fun onLinkPropertiesChanged(network: Network, linkProperties: LinkProperties) {
            MeowDiagnostics.log(
                TAG,
                "onLinkPropertiesChanged network=$network interface=${linkProperties.interfaceName}",
            )
            updateNetwork(network)
        }

        override fun onLost(network: Network) {
            Log.w(TAG, "onLost network=$network")
            MeowDiagnostics.log(TAG, "onLost ${describeNetwork(network)}")
            val lostFailedWifi = synchronized(lock) {
                val failed = wifiFailover?.first == network
                if (failed || wifiFailover?.second == network) clearWifiFailoverLocked()
                failed
            }
            val replacementNetwork = resolveBestNetwork(exclude = network)
            val decision = synchronized(lock) {
                decideLostNetworkCallback(currentNetwork, replacementNetwork, network).also {
                    if (it.shouldCheckInterface) selectedNetworkLossSerial++
                    currentNetwork = it.nextNetwork
                }
            }
            if (decision.shouldCheckInterface) {
                notifyListener(immediate = true)
            } else if (lostFailedWifi) {
                // The selected network is cellular, so the usual loss path skips this callback.
                refreshPhysicalDefault()
            }
        }
    }

    private val defaultCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) = refreshPhysicalDefault()
        override fun onLost(network: Network) = refreshPhysicalDefault()
    }

    internal fun refreshPhysicalDefault() {
        // Query outside the callback itself, after Android publishes the new default.
        networkHandler.post {
            val preferred = resolveBestNetwork()
            val changed = synchronized(lock) {
                if (!started || currentNetwork == preferred) false else {
                    currentNetwork = preferred
                    true
                }
            }
            if (changed) notifyListener(immediate = true)
        }
    }

    fun start() {
        synchronized(lock) {
            if (started) {
                return
            }
            started = true
            interfaceUpdateGate.reset()
        }
        Log.i(TAG, "start")
        MeowDiagnostics.log(TAG, "start current=${describeCurrentState()}")
        register()
        startHeartbeat()
    }

    fun stop() {
        synchronized(lock) {
            if (!started) {
                return
            }
            started = false
            currentNetwork = null
            appliedInterfaceKey = null
            committedPhysicalKey = null
            committedServerNetwork = null
            clearWifiFailoverLocked()
            wifiFailoverProbeGeneration = null
            interfaceUpdateGate.reset()
            pendingNotifyRunnable?.let(networkHandler::removeCallbacks)
            pendingNotifyRunnable = null
        }
        Log.i(TAG, "stop")
        MeowDiagnostics.log(TAG, "stop current=${describeCurrentState()}")
        advanceNotifyGeneration()
        networkInterfaceGeneration.incrementAndGet()
        MeowVpnService.setUnderlyingNetwork(null, "monitor_stop")
        stopHeartbeat()
        runCatching {
            MeowApplication.connectivity.unregisterNetworkCallback(callback)
        }
        runCatching {
            MeowApplication.connectivity.unregisterNetworkCallback(defaultCallback)
        }
    }

    fun refreshHeartbeat() {
        val currentlyStarted = synchronized(lock) { started }
        if (!currentlyStarted) {
            return
        }
        startHeartbeat()
    }

    private fun startHeartbeat() {
        heartbeatFuture?.cancel(false)
        if (!MeowApplication.networkHeartbeatEnabled) return
        val intervalSeconds = MeowApplication.networkHeartbeatIntervalSeconds
        heartbeatFuture = heartbeatExecutor.scheduleWithFixedDelay(
            { runCatching { heartbeatTick() }.onFailure { Log.e(TAG, "heartbeat failed", it) } },
            intervalSeconds,
            intervalSeconds,
            TimeUnit.SECONDS,
        )
    }

    private fun stopHeartbeat() {
        heartbeatFuture?.cancel(false)
        heartbeatFuture = null
    }

    private fun heartbeatTick() {
        val cached = synchronized(lock) {
            if (!started) return
            currentNetwork
        }
        val best = resolveBestNetwork()
        if (best != cached) {
            synchronized(lock) {
                if (!started || currentNetwork != cached) return
                currentNetwork = best
            }
            Log.i(TAG, "heartbeat divergence cached=$cached best=$best")
            notifyListener(force = best == null)
        } else if (cached != null && listenerInterfaceLikelyStale(cached)) {
            Log.i(TAG, "heartbeat re-assert cached=$cached")
            notifyListener(force = true)
        } else if (cached != null) {
            Log.d(TAG, "heartbeat current network remains valid cached=$cached")
        }
    }

    private fun listenerInterfaceLikelyStale(network: Network): Boolean {
        val name = MeowApplication.connectivity.getLinkProperties(network)?.interfaceName ?: return true
        val index = runCatching { NetworkInterface.getByName(name)?.index ?: -1 }.getOrDefault(-1)
        val key = physicalInterfaceKey(network, name, index)
        return index < 0 || synchronized(lock) { appliedInterfaceKey != key }
    }

    fun require(): Network {
        val cached = synchronized(lock) { currentNetwork }
        cached?.takeIf(::isSelectableNetwork)?.let {
            MeowDiagnostics.log(TAG, "require reused cached ${describeNetwork(it)}")
            return it
        }
        val ready = CountDownLatch(1)
        repeat(20) {
            val current = synchronized(lock) { currentNetwork }
            if (current?.let(::isSelectableNetwork) == true) {
                ready.countDown()
            }
            if (ready.await(100, TimeUnit.MILLISECONDS)) {
                synchronized(lock) { currentNetwork }?.takeIf(::isSelectableNetwork)?.let {
                    MeowDiagnostics.log(TAG, "require waited current ${describeNetwork(it)}")
                    return it
                }
            }
        }
        synchronized(lock) { currentNetwork }?.takeIf(::isSelectableNetwork)?.let {
            MeowDiagnostics.log(TAG, "require late current ${describeNetwork(it)}")
            return it
        }
        return requirePhysicalNetwork()
    }

    /**
     * Resolves a usable physical network without changing the network owned by
     * the running VPN. Control-plane downloads and platform DNS use this path:
     * selecting a direct fallback must never trigger a libbox interface switch.
     */
    fun requirePhysicalNetwork(): Network {
        resolveBestNetwork()?.let {
            MeowDiagnostics.log(TAG, "physical network resolved ${describeNetwork(it)}")
            return it
        }
        val active = MeowApplication.connectivity.activeNetwork
        return if (active != null && isSelectableNetwork(active)) {
            MeowDiagnostics.log(TAG, "physical network fallback active ${describeNetwork(active)}")
            active
        } else {
            error("missing physical network")
        }
    }

    fun currentNetworkSnapshot(): Network? = synchronized(lock) { currentNetwork }

    internal fun isUpstreamReadyForRecovery(): Boolean {
        val network = currentNetworkSnapshot()?.takeIf(::isSelectableNetwork) ?: return false
        if (MeowApplication.connectivity.getNetworkCapabilities(network)
                ?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) == true
        ) return currentNetworkSnapshot() == network
        return probeInternet(network) && currentNetworkSnapshot() == network && isSelectableNetwork(network)
    }

    private fun probeInternet(network: Network): Boolean =
        runCatching {
            val connection = network.openConnection(
                java.net.URL("https://cp.cloudflare.com/"),
                java.net.Proxy.NO_PROXY,
            ) as java.net.HttpURLConnection
            try {
                connection.connectTimeout = 2_000
                connection.readTimeout = 2_000
                connection.instanceFollowRedirects = false
                connection.responseCode == 204
            } finally {
                connection.disconnect()
            }
        }.getOrDefault(false)

    /** Called once per upstream generation after a conclusive VPN probe failure. */
    internal fun tryWifiFailover(generation: Long, canApply: () -> Boolean): Boolean {
        val wifi = currentNetworkSnapshot() ?: return false
        if (serverNetworkType(wifi) != ServerNetwork.WIFI || !canApply()) return false
        val mobile = resolveBestNetwork(exclude = wifi, requiredTransport = ServerNetwork.MOBILE)
            ?.takeIf(::hasValidatedInternet) ?: return false
        synchronized(lock) {
            if (!started || currentNetwork != wifi || generation != networkInterfaceGeneration.get() ||
                generation == wifiFailoverProbeGeneration
            ) return false
            wifiFailoverProbeGeneration = generation
        }
        if (probeInternet(wifi) || !canApply() || !probeInternet(mobile) ||
            !canApply() || !hasValidatedInternet(mobile)
        ) return false
        synchronized(lock) {
            if (!started || currentNetwork != wifi || generation != networkInterfaceGeneration.get()) return false
            val fallback = wifi to mobile
            wifiFailover = fallback
            currentNetwork = mobile
            scheduleWifiRecoveryLocked(fallback, WIFI_RECOVERY_DELAY_MS)
        }
        MeowDiagnostics.log(TAG, "wifi_probe_failed switching_to_cellular generation=$generation")
        notifyListener(immediate = true)
        runCatching { MeowApplication.connectivity.reportNetworkConnectivity(wifi, false) }
        return true
    }

    private fun hasValidatedInternet(network: Network): Boolean =
        MeowApplication.connectivity.getNetworkCapabilities(network)
            ?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) == true

    private fun scheduleWifiRecoveryLocked(fallback: Pair<Network, Network>, delayMillis: Long) {
        wifiRecoveryFuture = heartbeatExecutor.schedule({
            val (wifi, mobile) = fallback
            val generation = synchronized(lock) {
                if (!started || wifiFailover !== fallback || currentNetwork != mobile) return@schedule
                networkInterfaceGeneration.get()
            }
            val recovered = hasValidatedInternet(wifi) && hasUsableNetworkInterface(wifi) &&
                probeInternet(wifi)
            synchronized(lock) {
                if (!started || wifiFailover !== fallback || currentNetwork != mobile) return@schedule
                if (recovered && generation == networkInterfaceGeneration.get() &&
                    hasValidatedInternet(wifi)
                ) {
                    clearWifiFailoverLocked()
                } else {
                    scheduleWifiRecoveryLocked(fallback, minOf(delayMillis * 2, WIFI_RECOVERY_MAX_DELAY_MS))
                    return@schedule
                }
            }
            MeowDiagnostics.log(TAG, "wifi_probe_recovered generation=$generation")
            refreshPhysicalDefault()
        }, delayMillis, TimeUnit.MILLISECONDS)
    }

    private fun clearWifiFailoverLocked() {
        wifiFailover = null
        wifiRecoveryFuture?.cancel(false)
        wifiRecoveryFuture = null
    }

    internal fun serverNetworkSnapshot(): ServerNetworkSnapshot? = synchronized(lock) {
        committedServerNetwork?.takeIf {
            appliedInterfaceKey != null && currentNetwork == it.first &&
                networkInterfaceGeneration.get() == it.second.generation
        }?.second
    }

    internal fun selectedVpnUpstream(): Network? = synchronized(lock) {
        currentNetwork.takeIf { started }
    }

    internal fun diagnosticTransport(): String {
        val network = selectedVpnUpstream() ?: resolveBestNetwork() ?: return "unavailable"
        return MeowApplication.connectivity.getNetworkCapabilities(network)
            ?.let(::describeTransports) ?: "unknown"
    }

    internal fun clearWifiFailover() {
        val changed = synchronized(lock) {
            if (wifiFailover == null) false else {
                clearWifiFailoverLocked()
                true
            }
        }
        if (changed) refreshPhysicalDefault()
    }

    internal fun whileServerNetworkCurrent(expected: ServerNetworkSnapshot, action: () -> Unit) {
        if (serverNetworkSnapshot() != expected) return
        synchronized(lock) {
            val committed = committedServerNetwork ?: return
            if (committed.second == expected && appliedInterfaceKey != null &&
                currentNetwork == committed.first && networkInterfaceGeneration.get() == expected.generation
            ) action()
        }
    }

    internal fun upstreamServerNetworkSnapshot(): ServerNetworkSnapshot? {
        val network = resolveBestNetwork() ?: return null
        val type = serverNetworkType(network) ?: return null
        return ServerNetworkSnapshot(type, networkInterfaceGeneration.get(), network.networkHandle)
    }

    private fun serverNetworkType(network: Network): ServerNetwork? =
        MeowApplication.connectivity.getNetworkCapabilities(network)?.let(::serverNetworkType)

    private fun serverNetworkType(capabilities: NetworkCapabilities): ServerNetwork? =
        when {
            capabilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN) -> null
            capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> ServerNetwork.WIFI
            capabilities.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> ServerNetwork.MOBILE
            else -> null
        }

    fun awaitUsableDefaultInterface(timeoutMs: Long = 1_500L): Boolean {
        val deadline = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() <= deadline) {
            val network = resolveBestNetwork()
            if (network != null) {
                synchronized(lock) {
                    if (started) currentNetwork = network
                }
                val interfaceName =
                    MeowApplication.connectivity.getLinkProperties(network)?.interfaceName
                val index = if (interfaceName.isNullOrBlank()) {
                    -1
                } else {
                    runCatching { NetworkInterface.getByName(interfaceName)?.index ?: -1 }
                        .getOrDefault(-1)
                }
                if (!interfaceName.isNullOrBlank() && index >= 0) {
                    MeowDiagnostics.log(
                        TAG,
                        "awaitUsableDefaultInterface ready interface=$interfaceName index=$index " +
                            "current=${describeNetwork(network)}",
                    )
                    return true
                }
            }
            try {
                Thread.sleep(100)
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
                return false
            }
        }
        MeowDiagnostics.log(
            TAG,
            "awaitUsableDefaultInterface timed out current=${describeCurrentState()}",
        )
        return false
    }

    fun currentInterfaceState(reason: String = "query"): InterfaceState {
        val network = resolveBestNetwork()
        val interfaceName = network?.let {
            MeowApplication.connectivity.getLinkProperties(it)?.interfaceName
        }?.trim().orEmpty()
        val index = if (interfaceName.isEmpty()) {
            -1
        } else {
            runCatching { NetworkInterface.getByName(interfaceName)?.index ?: -1 }
                .getOrDefault(-1)
        }
        val key = physicalInterfaceKey(network, interfaceName, index)
        val (delivered, generation) = synchronized(lock) {
            (listener != null && appliedInterfaceKey == key) to networkInterfaceGeneration.get()
        }
        return InterfaceState(
            available = interfaceName.isNotEmpty() && index >= 0 && delivered,
            interfaceName = interfaceName,
            interfaceIndex = index,
            generation = generation,
            reason = reason,
            updatedAtMillis = System.currentTimeMillis(),
        )
    }

    fun setListener(newListener: InterfaceUpdateListener?) {
        synchronized(lock) {
            listener = newListener
            appliedInterfaceKey = null
            interfaceUpdateGate.reset()
        }
        advanceNotifyGeneration()
        if (newListener != null) {
            MeowDiagnostics.log(
                TAG,
                "listener_attached force_default_interface current=${describeCurrentState()}",
            )
            // libbox reads DefaultInterface() as soon as Start returns. Deliver
            // the initial physical interface before returning to Go, otherwise
            // it can mistake a still-pending Android callback for network loss.
            val physicalNetworkAvailable = resolveBestNetwork() != null
            val initialInterfaceApplied = physicalNetworkAvailable &&
                reassertDefaultInterfaceAndWait("listener_attached")
            MeowDiagnostics.log(
                TAG,
                "listener_initial_interface available=$physicalNetworkAvailable " +
                    "applied=$initialInterfaceApplied",
            )
            if (!initialInterfaceApplied) {
                // A transport may still be appearing (or the synchronous
                // delivery may time out). Keep the normal callback path alive.
                notifyListener(immediate = true, force = true)
            }
        } else {
            MeowDiagnostics.log(TAG, "listener_detached current=${describeCurrentState()}")
        }
    }

    fun clearListener(closingListener: InterfaceUpdateListener?) {
        val detached = synchronized(lock) {
            if (!shouldDetachInterfaceListener(listener, closingListener)) {
                false
            } else {
                listener = null
                appliedInterfaceKey = null
                interfaceUpdateGate.reset()
                true
            }
        }
        if (detached) {
            advanceNotifyGeneration()
            MeowDiagnostics.log(TAG, "listener_detached current=${describeCurrentState()}")
        } else {
            MeowDiagnostics.log(TAG, "stale_listener_detach_ignored")
        }
    }

    fun reassertDefaultInterface(reason: String) {
        val hasListener = synchronized(lock) { listener != null }
        MeowDiagnostics.log(
            TAG,
            "reassertDefaultInterface reason=$reason listener=$hasListener current=${describeCurrentState()}",
        )
        if (!hasListener) return
        notifyListener(immediate = true, force = true)
    }

    /** Start is not ready for URLTest until libbox has accepted the physical interface. */
    fun reassertDefaultInterfaceAfterStart(): Boolean {
        val applied = reassertDefaultInterfaceAndWait("after_start_or_reload_service")
        if (!applied) {
            // A successful TUN start is not a terminal failure just because
            // Android has not accepted its upstream yet. Keep readiness false
            // and let the same bounded, cancellable native recovery run.
            reassertDefaultInterface("post_start_interface_pending")
        }
        return applied
    }

    /** Synchronous acknowledgement; a cached pre-TUN delivery is not enough. */
    fun reassertDefaultInterfaceAndWait(reason: String, timeoutMs: Long = 1_500L): Boolean {
        val deadline = System.currentTimeMillis() + timeoutMs
        repeat(3) {
            // The initial core callback can precede TUN establishment. Its
            // cached interface does not prove Android accepted the VPN's
            // underlying network. Always perform the requested reassertion.
            if (synchronized(lock) { listener == null }) {
                MeowDiagnostics.log(TAG, "interface_reassert_missing_listener reason=$reason")
                return false
            }
            val remaining = deadline - System.currentTimeMillis()
            if (remaining <= 0L) return false
            val generation = advanceNotifyGeneration()
            val updated = runCatching {
                notifyExecutor.submit<Boolean> {
                    notifyListenerInternal(generation, null, force = true)
                }.get(remaining, TimeUnit.MILLISECONDS)
            }.getOrElse { error ->
                MeowDiagnostics.log(TAG, "interface_reassert_failed reason=$reason", error)
                false
            }
            if (updated) return true
            try {
                Thread.sleep(50)
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
                return false
            }
        }
        return false
    }

    private fun updateNetwork(network: Network) {
        if (!isBaseUsableNetwork(network)) {
            Log.i(TAG, "ignore unusable network=$network")
            MeowDiagnostics.log(TAG, "ignore unusable ${describeNetwork(network)}")
            val replacementNetwork = resolveBestNetwork(exclude = network)
            val decision = synchronized(lock) {
                decideLostNetworkCallback(currentNetwork, replacementNetwork, network).also {
                    if (it.shouldCheckInterface) selectedNetworkLossSerial++
                    currentNetwork = it.nextNetwork
                }
            }
            if (decision.shouldCheckInterface) {
                // Ordinary Android callbacks are never forced. The listener's
                // interface key suppresses duplicates before setUnderlyingNetworks
                // or libbox updateDefaultInterface is called.
                notifyListener(immediate = true)
            }
            return
        }
        val preferredNetwork = resolveBestNetwork()
        var previousNetwork: Network? = null
        val decision = synchronized(lock) {
            previousNetwork = currentNetwork
            decideUsableNetworkCallback(currentNetwork, preferredNetwork, network).also {
                currentNetwork = it.nextNetwork
            }
        }
        Log.i(
            TAG,
            "updateNetwork network=$network preferred=$preferredNetwork " +
                "checkInterface=${decision.shouldCheckInterface}",
        )
        MeowDiagnostics.log(
            TAG,
            "updateNetwork event=${describeNetwork(network)} preferred=${describeNetwork(preferredNetwork)} " +
                "previous=${describeNetwork(previousNetwork)} " +
                "checkInterface=${decision.shouldCheckInterface} force=false",
        )
        if (decision.shouldCheckInterface) {
            notifyListener(immediate = decision.nextNetwork != previousNetwork)
        }
    }

    private fun notifyListener(immediate: Boolean = false, force: Boolean = false) {
        val generation = advanceNotifyGeneration()
        val capturedNetwork = synchronized(lock) {
            if (listener == null) return
            currentNetwork
        }
        val runnable = Runnable {
            notifyExecutor.execute {
                dispatchInterfaceUpdate(generation, capturedNetwork, force, 0)
            }
        }
        networkHandler.post {
            pendingNotifyRunnable?.let(networkHandler::removeCallbacks)
            pendingNotifyRunnable = runnable
            if (immediate) {
                networkHandler.post(runnable)
            } else {
                networkHandler.postDelayed(runnable, NETWORK_CHANGE_DEBOUNCE_MS)
            }
        }
    }

    private fun advanceNotifyGeneration(): Long = synchronized(lock) {
        interfaceRetryFuture?.cancel(false)
        interfaceRetryFuture = null
        notifyDebounceGeneration.incrementAndGet()
    }

    private fun dispatchInterfaceUpdate(generation: Long, network: Network?, force: Boolean, attempt: Int) {
        val updated = runCatching { notifyListenerInternal(generation, network, force) }
            .onFailure { MeowDiagnostics.log(TAG, "interface_update_failed attempt=$attempt", it) }
            .getOrDefault(false)
        if (updated) return
        synchronized(lock) {
            if (listener == null || notifyDebounceGeneration.get() != generation) return
            if (attempt >= interfaceRetryDelaysMillis.size) {
                MeowDiagnostics.log(TAG, "interface_retry_exhausted attempts=${attempt + 1}")
                return
            }
            interfaceRetryFuture?.cancel(false)
            interfaceRetryFuture = heartbeatExecutor.schedule({
                if (notifyDebounceGeneration.get() != generation) return@schedule
                notifyExecutor.execute {
                    // Resolve the current physical network again. Never pin the
                    // network captured before a handover or a Doze exit.
                    dispatchInterfaceUpdate(generation, null, false, attempt + 1)
                }
            }, interfaceRetryDelaysMillis[attempt], TimeUnit.MILLISECONDS)
        }
    }

    private fun notifyListenerInternal(
        generation: Long,
        capturedNetwork: Network?,
        force: Boolean,
    ): Boolean {
        if (notifyDebounceGeneration.get() != generation) return false
        val currentListener = synchronized(lock) { listener } ?: return false
        val bestNetwork = resolveBestNetwork()
        val effectiveNetwork = bestNetwork ?: capturedNetwork?.takeIf(::isSelectableNetwork)
        if (effectiveNetwork == null) {
            if (notifyDebounceGeneration.get() != generation) return false
            val gateDecision = interfaceUpdateGate.evaluate("none", force)
            if (!gateDecision.shouldDispatch) return false
            Log.i(TAG, "updateDefaultInterface: none")
            MeowDiagnostics.log(TAG, "updateDefaultInterface none current=${describeCurrentState()}")
            MeowVpnService.setUnderlyingNetwork(
                null,
                if (force) "default_interface_lost_forced" else "default_interface_lost",
            )
            val nextGen = if (!gateDecision.duplicate) {
                networkInterfaceGeneration.incrementAndGet()
            } else {
                networkInterfaceGeneration.get()
            }
            SingboxController.noteNetworkGeneration(nextGen)
            MeowBasePlatformInterface.cancelPendingDnsQueries("default_interface_lost")
            MeowBoxService.onDefaultNetworkChanged(false)
            val updated = runCatching { currentListener.updateDefaultInterface("", -1, false, false) }
                .onFailure {
                    interfaceUpdateGate.failed("none")
                    Log.e(TAG, "updateDefaultInterface failed", it)
                }.isSuccess
            if (updated) synchronized(lock) {
                if (listener === currentListener) {
                    appliedInterfaceKey = null
                    committedPhysicalKey = null
                    committedServerNetwork = null
                }
            }
            if (!gateDecision.duplicate) {
                SingboxController.emitNetworkChanged(
                    "default_interface_lost",
                    describeCurrentState(),
                    null,
                    -1,
                    nextGen,
                )
            }
            return false
        }
        synchronized(lock) {
            if (listener !== currentListener || notifyDebounceGeneration.get() != generation) return false
            if (started) currentNetwork = effectiveNetwork
        }
        val properties = MeowApplication.connectivity.getLinkProperties(effectiveNetwork)
        val interfaceName = properties?.interfaceName
        if (interfaceName.isNullOrBlank()) {
            if (notifyDebounceGeneration.get() != generation) return false
            val gateDecision = interfaceUpdateGate.evaluate("missing:$effectiveNetwork", force)
            if (!gateDecision.shouldDispatch) return false
            Log.w(TAG, "updateDefaultInterface: missing link properties for $effectiveNetwork")
            MeowVpnService.setUnderlyingNetwork(
                null,
                if (force) "default_interface_missing_forced" else "default_interface_missing",
            )
            val nextGen = if (!gateDecision.duplicate) {
                networkInterfaceGeneration.incrementAndGet()
            } else {
                networkInterfaceGeneration.get()
            }
            SingboxController.noteNetworkGeneration(nextGen)
            MeowBasePlatformInterface.cancelPendingDnsQueries("default_interface_missing")
            MeowBoxService.onDefaultNetworkChanged(false)
            runCatching { currentListener.updateDefaultInterface("", -1, false, false) }
                .onFailure {
                    interfaceUpdateGate.failed("missing:$effectiveNetwork")
                    Log.e(TAG, "updateDefaultInterface failed", it)
                }.onSuccess {
                    synchronized(lock) {
                        if (listener === currentListener) {
                            appliedInterfaceKey = null
                            committedPhysicalKey = null
                            committedServerNetwork = null
                        }
                    }
                }
            if (!gateDecision.duplicate) {
                SingboxController.emitNetworkChanged(
                    "default_interface_missing",
                    describeNetwork(effectiveNetwork),
                    null,
                    -1,
                    nextGen,
                )
            }
            return false
        }
        var index = -1
        for (attempt in 0 until 10) {
            if (notifyDebounceGeneration.get() != generation) return false
            index = runCatching { NetworkInterface.getByName(interfaceName)?.index ?: -1 }
                .getOrDefault(-1)
            if (index >= 0) break
            try {
                Thread.sleep(100)
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
                return false
            }
        }
        if (notifyDebounceGeneration.get() != generation) return false
        if (index < 0) {
            MeowDiagnostics.log(TAG, "interface_index_unavailable interface=$interfaceName")
            return false
        }
        val notifyKey = physicalInterfaceKey(effectiveNetwork, interfaceName, index, properties)
        val gateDecision = synchronized(lock) {
            if (listener !== currentListener || notifyDebounceGeneration.get() != generation) return false
            // An attempted delivery is not a committed interface. A newer
            // Android callback may have superseded it while libbox was busy.
            if (appliedInterfaceKey != notifyKey) interfaceUpdateGate.failed(notifyKey)
            interfaceUpdateGate.evaluate(notifyKey, force)
        }
        if (!gateDecision.shouldDispatch) {
            return synchronized(lock) { listener === currentListener && appliedInterfaceKey == notifyKey }
        }
        Log.i(TAG, "updateDefaultInterface: $interfaceName index=$index")
        MeowDiagnostics.log(
            TAG,
            "updateDefaultInterface interface=$interfaceName index=$index force=$force " +
                "duplicate=${gateDecision.duplicate} " +
                "current=${describeNetwork(effectiveNetwork)}",
        )
        val bindingRequired = MeowVpnService.requiresUnderlyingNetworkBinding()
        val bindingApplied = MeowVpnService.setUnderlyingNetwork(
            effectiveNetwork,
            if (force && gateDecision.duplicate) {
                "default_interface_reassert"
            } else if (force) {
                "default_interface_forced"
            } else {
                "default_interface"
            },
        )
        val updated = runCatching {
            currentListener.updateDefaultInterface(interfaceName, index, false, false)
        }.onFailure {
            interfaceUpdateGate.failed(notifyKey)
            Log.e(TAG, "updateDefaultInterface failed", it)
        }.isSuccess
        if (!updated || (bindingRequired && !bindingApplied)) {
            interfaceUpdateGate.failed(notifyKey)
            synchronized(lock) {
                if (listener === currentListener) appliedInterfaceKey = null
            }
            MeowDiagnostics.log(TAG, "interface_not_ready coreApplied=$updated bindingApplied=$bindingApplied bindingRequired=$bindingRequired")
            return false
        }
        val physicalChanged: Boolean
        val becameReady: Boolean
        val nextGen: Long
        val serverNetwork = serverNetworkType(effectiveNetwork)
        synchronized(lock) {
            if (listener !== currentListener || notifyDebounceGeneration.get() != generation) return false
            becameReady = appliedInterfaceKey == null
            appliedInterfaceKey = notifyKey
            physicalChanged = committedPhysicalKey != notifyKey
            committedPhysicalKey = notifyKey
            nextGen = if (physicalChanged) networkInterfaceGeneration.incrementAndGet() else networkInterfaceGeneration.get()
            committedServerNetwork = serverNetwork?.let {
                effectiveNetwork to ServerNetworkSnapshot(it, nextGen, effectiveNetwork.networkHandle)
            }
        }
        SingboxController.noteNetworkGeneration(nextGen)
        if (physicalChanged) {
            MeowBasePlatformInterface.cancelPendingDnsQueries("network_handover:$interfaceName")
        }
        MeowBoxService.onDefaultNetworkChanged(true, nextGen.takeIf { physicalChanged || becameReady })
        if (physicalChanged) {
            SingboxController.emitNetworkChanged(
                "default_interface",
                describeNetwork(effectiveNetwork),
                interfaceName,
                index,
                nextGen,
                effectiveNetwork.networkHandle,
            )
            // The monitor belongs to the foreground VPN service. Wake the
            // runtime here rather than waiting for Flutter to resume, so a
            // transport handover also recovers while the app is backgrounded.
            MeowVpnService.requestRuntimeRecoveryAfterNetworkChange(
                "default_interface:$interfaceName",
            )
        }
        return true
    }

    private fun physicalInterfaceKey(
        network: Network?,
        name: String,
        index: Int,
        properties: LinkProperties? = network?.let { MeowApplication.connectivity.getLinkProperties(it) },
    ): String {
        val addresses = properties?.linkAddresses?.map {
            "${it.address.hostAddress}/${it.prefixLength}"
        }?.sorted().orEmpty()
        val routes = properties?.routes?.map { it.toString() }?.sorted().orEmpty()
        val dns = properties?.dnsServers?.map { it.hostAddress }.orEmpty()
        val lossSerial = synchronized(lock) { selectedNetworkLossSerial }
        return "$network:$name:$index:$addresses:$routes:$dns:$lossSerial"
    }

    private fun resolveBestNetwork(
        exclude: Network? = null,
        requiredTransport: ServerNetwork? = null,
    ): Network? {
        val connectivity = MeowApplication.connectivity
        val active = connectivity.activeNetwork
        val candidates = connectivity.allNetworks
            .mapNotNull { network ->
                if (network == exclude) return@mapNotNull null
                val capabilities = connectivity.getNetworkCapabilities(network) ?: return@mapNotNull null
                if (!isBaseUsableNetwork(capabilities)) return@mapNotNull null
                if (requiredTransport == ServerNetwork.MOBILE &&
                    !capabilities.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)
                ) return@mapNotNull null
                val isActive = active == network
                val isValidated =
                    capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
                NetworkCandidate(
                    network = network,
                    capabilities = capabilities,
                    isActive = isActive,
                    isValidated = isValidated,
                    score = networkScore(capabilities, isActive, isValidated),
                )
            }
        val current = synchronized(lock) { currentNetwork }
        val failover = if (exclude == null && requiredTransport == null) {
            synchronized(lock) { wifiFailover }
        } else null
        val activeFailover = failover?.takeIf { (wifi, mobile) ->
            candidates.any { it.network == wifi && it.isValidated } &&
                candidates.any { it.network == mobile && it.isValidated } &&
                hasUsableNetworkInterface(mobile)
        }
        if (failover != null && activeFailover == null) {
            synchronized(lock) { if (wifiFailover === failover) clearWifiFailoverLocked() }
        }
        val selectedNetwork = selectDefaultNetworkCandidate(
            candidates = candidates.map { candidate ->
                DefaultNetworkCandidate(
                    value = candidate.network,
                    isActive = candidate.isActive,
                    isValidated = candidate.isValidated,
                    hasUsableInterface = hasUsableNetworkInterface(candidate.network),
                    score = candidate.score,
                    isCaptivePortal = candidate.capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_CAPTIVE_PORTAL),
                    transport = serverNetworkType(candidate.capabilities),
                    isHeadUnit = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                        candidate.capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_HEAD_UNIT),
                )
            },
            current = current,
            wifiExceptionsEnabled = NetworkServerPreferences.wifiExceptionsActive(),
            wifiFailover = activeFailover,
        )?.value
        val selected = candidates.firstOrNull { it.network == selectedNetwork }
        if (selected == null && candidates.isNotEmpty()) {
            MeowDiagnostics.log(
                TAG,
                "resolveBestNetwork none selectable candidates=${candidates.size} " +
                    "exclude=${describeNetwork(exclude)}",
            )
        }
        return selected?.network?.also {
            val fallback = when {
                selected.isValidated -> ""
                selected.isActive -> " fallback_unvalidated=true"
                else -> " fallback_interface=true"
            }
            Log.i(TAG, "resolveBestNetwork -> $it")
            MeowDiagnostics.log(
                TAG,
                "resolveBestNetwork -> ${describeNetwork(it, selected.capabilities)} " +
                    "exclude=${describeNetwork(exclude)} candidates=${candidates.size}$fallback",
            )
        }
    }

    private fun isBaseUsableNetwork(network: Network): Boolean {
        val capabilities = MeowApplication.connectivity.getNetworkCapabilities(network) ?: return false
        return isBaseUsableNetwork(capabilities)
    }

    private fun isBaseUsableNetwork(capabilities: NetworkCapabilities): Boolean {
        if (!capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) {
            return false
        }
        if (!capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_RESTRICTED)) {
            return false
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
            !capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_FOREGROUND)
        ) {
            return false
        }
        if (capabilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) {
            return false
        }
        return true
    }

    private fun isSelectableNetwork(network: Network): Boolean {
        val capabilities = MeowApplication.connectivity.getNetworkCapabilities(network) ?: return false
        if (!isBaseUsableNetwork(capabilities)) return false
        val active = MeowApplication.connectivity.activeNetwork == network
        val validated = capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
        return validated || active || hasUsableNetworkInterface(network)
    }

    private fun hasUsableNetworkInterface(network: Network): Boolean {
        val interfaceName = MeowApplication.connectivity
            .getLinkProperties(network)
            ?.interfaceName
            ?.takeIf { it.isNotBlank() }
            ?: return false
        return runCatching { NetworkInterface.getByName(interfaceName)?.index ?: -1 }
            .getOrDefault(-1) >= 0
    }

    private fun networkScore(
        capabilities: NetworkCapabilities,
        isActive: Boolean,
        isValidated: Boolean,
    ): Int {
        var score = 0
        if (isValidated) {
            score += 100
        }
        if (isActive) {
            score += 40
        }
        if (capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) {
            score += 30
        }
        if (capabilities.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)) {
            score += 20
        }
        if (capabilities.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)) {
            score += 10
        }
        return score
    }

    private fun describeTransports(capabilities: NetworkCapabilities): String {
        val transports = mutableListOf<String>()
        if (capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) transports += "wifi"
        if (capabilities.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)) transports += "cellular"
        if (capabilities.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)) transports += "ethernet"
        if (capabilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) transports += "vpn"
        if (transports.isEmpty()) transports += "other"
        return transports.joinToString(",")
    }

    fun describeNetwork(network: Network?): String {
        return describeNetwork(network, null)
    }

    fun describeNetwork(network: Network?, capabilities: NetworkCapabilities? = null): String {
        if (network == null) return "network=null"
        val connectivity = MeowApplication.connectivity
        val resolvedCapabilities = capabilities ?: connectivity.getNetworkCapabilities(network)
        val linkProperties = connectivity.getLinkProperties(network)
        val active = connectivity.activeNetwork == network
        val transports = resolvedCapabilities?.let(::describeTransports) ?: "unknown"
        val validated = resolvedCapabilities?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
        val internet = resolvedCapabilities?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        val restricted = resolvedCapabilities?.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_RESTRICTED)
        val vpn = resolvedCapabilities?.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
        val interfaceName = linkProperties?.interfaceName ?: "unknown"
        return buildString {
            append("network=")
            append(network)
            append(" active=")
            append(active)
            append(" interface=")
            append(interfaceName)
            append(" validated=")
            append(validated)
            append(" internet=")
            append(internet)
            append(" notRestricted=")
            append(restricted)
            append(" vpn=")
            append(vpn)
            append(" transports=")
            append(transports)
        }
    }

    fun describeCurrentState(): String {
        val active = MeowApplication.connectivity.activeNetwork
        val current = synchronized(lock) { currentNetwork }
        return "current=${describeNetwork(current)} active=${describeNetwork(active)}"
    }

    private fun register() {
        // Standby transports can gain validation while the current network stays
        // connected. Observe all physical candidates so that change is delivered.
        runCatching {
            MeowDiagnostics.log(TAG, "register method=registerNetworkCallback(networkHandler) sdk=${Build.VERSION.SDK_INT}")
            MeowApplication.connectivity.registerNetworkCallback(request, callback, networkHandler)
        }.onFailure {
            SingboxController.log("error", "default network callback failed: ${it.message}")
        }
        runCatching {
            MeowApplication.connectivity.registerDefaultNetworkCallback(defaultCallback, networkHandler)
        }.onFailure {
            MeowDiagnostics.log(TAG, "Android default network callback registration failed", it)
        }
    }
}
