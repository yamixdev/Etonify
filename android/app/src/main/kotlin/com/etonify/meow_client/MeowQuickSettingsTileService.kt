package com.etonify.meow_client

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import android.util.Log
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import com.etonify.meow_client.singbox.MeowBoxService
import com.etonify.meow_client.singbox.MeowProxyService
import com.etonify.meow_client.singbox.MeowProbeService
import com.etonify.meow_client.singbox.MeowVpnService
import com.etonify.meow_client.singbox.NetworkServerProfile
import com.etonify.meow_client.singbox.RuntimeServiceModeResolver
import com.etonify.meow_client.singbox.SingboxController
import org.json.JSONObject

// Active tiles get one publication per listening window. SystemUI can merge
// a request with the binding it is already closing. Retry that change after
// unbinding, unless a newer binding has already published the latest state.
internal class QuickTileRefresh(private val requestListening: () -> Unit) {
    private var pending = false

    fun request() {
        pending = true
        requestListening()
    }

    fun onListening() {
        pending = false
    }

    fun onStopped() {
        if (pending) requestListening()
    }
}

class MeowQuickSettingsTileService : TileService() {
    companion object {
        private const val QUICK_TILE_LABEL_FILE = "quick_tile_label.txt"
        private const val TILE_LABEL = "Etonify"
        private const val MAX_LABEL_LENGTH = 18

        private val refresh = QuickTileRefresh {
            val app = MeowApplication.application
            try {
                TileService.requestListeningState(app, ComponentName(app, MeowQuickSettingsTileService::class.java))
            } catch (error: RuntimeException) {
                // SystemUI can reject a request during a user/profile switch.
                Log.w("MeowQuickTile", "Tile refresh unavailable", error)
            }
        }
        private var queuedStart: Long? = null
        private var stoppingGeneration: Long? = null

        fun requestRefresh(context: Context) {
            Handler(context.mainLooper).post { refresh.request() }
        }

        internal fun enqueueStart(context: Context, mode: String) {
            val stopRevision = SingboxController.externalStopRevision
            queuedStart = SingboxController.nextStartToken("quick_tile_start_request")
            val intent = Intent(context, serviceClass(mode)).setAction(MeowBoxService.ACTION_START)
                .putExtra(MeowBoxService.EXTRA_TILE_START, true)
                .putExtra(MeowBoxService.EXTRA_EXPECTED_EXTERNAL_STOP_REVISION, stopRevision)
            try {
                checkNotNull(context.startForegroundService(intent))
            } catch (error: RuntimeException) {
                queuedStart = null
                Log.w("MeowQuickTile", "Could not start runtime", error)
                Toast.makeText(context, R.string.quick_tile_failed, Toast.LENGTH_SHORT).show()
            }
            requestRefresh(context)
        }

        private fun serviceClass(mode: String): Class<out android.app.Service> =
            when (mode) {
                RuntimeServiceModeResolver.PROXY -> MeowProxyService::class.java
                RuntimeServiceModeResolver.PROBE -> MeowProbeService::class.java
                else -> MeowVpnService::class.java
            }

        internal fun configuredMode(): String? {
            val rawConfig = runCatching { MeowApplication.configFile.readText() }.getOrNull()
                ?: return null
            return runCatching {
                val inbounds = JSONObject(rawConfig).optJSONArray("inbounds") ?: return@runCatching null
                val types = buildList {
                    for (index in 0 until inbounds.length()) {
                        val type = inbounds.optJSONObject(index)?.optString("type").orEmpty()
                        if (type.isNotBlank()) add(type)
                    }
                }
                RuntimeServiceModeResolver.requestedMode(
                    null,
                    types,
                )
            }.getOrNull()
        }
    }

    override fun onTileAdded() {
        super.onTileAdded()
        requestRefresh(this)
    }

    override fun onStartListening() {
        super.onStartListening()
        refresh.onListening()
        updateTile()
    }

    override fun onStopListening() {
        super.onStopListening()
        refresh.onStopped()
    }

    private fun startQueued(): Boolean =
        queuedStart?.let(SingboxController::isStartTokenCurrent) == true

    override fun onClick() {
        super.onClick()
        val activeMode = SingboxController.confirmedRuntimeMode() ?: MeowBoxService.pendingRuntimeMode()
        if (activeMode == RuntimeServiceModeResolver.PROBE) {
            openApp()
            return
        }
        if (activeMode != null || startQueued()) {
            if (SingboxController.running) stoppingGeneration = SingboxController.activeRuntimeGeneration
            stopRuntime()
            requestRefresh(this)
            return
        }

        val hasConfig = runCatching {
            MeowApplication.configFile.exists() && MeowApplication.configFile.readText().isNotBlank()
        }.getOrDefault(false)
        if (!hasConfig) {
            Toast.makeText(this, "No VPN config yet", Toast.LENGTH_SHORT).show()
            openApp()
            return
        }

        val targetMode = configuredMode()
        if (targetMode == null) {
            Toast.makeText(this, "No VPN or proxy inbound enabled", Toast.LENGTH_SHORT).show()
            openApp()
            return
        }
        if (targetMode == RuntimeServiceModeResolver.VPN) {
            val vpnPrepareIntent = VpnService.prepare(this)
            if (vpnPrepareIntent != null) {
                val token = SingboxController.nextStartToken("quick_tile_permission")
                openIntent(
                    Intent(this, QuickTileVpnPermissionActivity::class.java)
                        .putExtra(QuickTileVpnPermissionActivity.START_TOKEN, token),
                )
                return
            }
        }

        startRuntime(targetMode)
    }

    private fun stopRuntime() {
        val stopToken = SingboxController.recordExternalStop("quick_tile_stop")
        // All runtime services live in this process. Starting a service to
        // send STOP too can enqueue a second shutdown after the first one.
        MeowBoxService.requestStopAll("quick_tile_stop")
        Handler(Looper.getMainLooper()).postDelayed({
            SingboxController.runIfStoppedForStartToken(stopToken) {
                stopService(Intent(this, MeowVpnService::class.java))
                stopService(Intent(this, MeowProxyService::class.java))
                stopService(Intent(this, MeowProbeService::class.java))
                MeowApplication.clearServiceState()
                MeowApplication.clearRuntimeIntent()
                requestRefresh(this)
            }
        }, 1_200L)
    }

    private fun startRuntime(targetMode: String) {
        val runningMode = SingboxController.serviceMode
        if (SingboxController.running && runningMode != targetMode) {
            startService(
                Intent(this, serviceClass(runningMode)).setAction(MeowBoxService.ACTION_STOP),
            )
            SingboxController.awaitStopped { stopped ->
                if (stopped) {
                    startRuntimeService(targetMode)
                } else {
                    SingboxController.log(
                        "error",
                        "quick tile mode switch aborted: $runningMode stop timed out",
                    )
                    requestRefresh(this)
                }
            }
            return
        }
        startRuntimeService(targetMode)
    }

    private fun startRuntimeService(mode: String) {
        enqueueStart(this, mode)
    }

    @SuppressLint("StartActivityAndCollapseDeprecated")
    private fun openApp() {
        val intent = packageManager.getLaunchIntentForPackage(packageName)
            ?.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            ?: Intent(this, MainActivity::class.java).addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP,
            )
        openIntent(intent)
    }

    @SuppressLint("StartActivityAndCollapseDeprecated")
    @Suppress("DEPRECATION")
    private fun openIntent(intent: Intent) {
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val pendingIntent = PendingIntent.getActivity(
                this,
                0,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            startActivityAndCollapse(pendingIntent)
        } else {
            startActivityAndCollapse(intent)
        }
    }

    private fun updateTile() {
        val mode = SingboxController.confirmedRuntimeMode()
        val active = mode == RuntimeServiceModeResolver.VPN || mode == RuntimeServiceModeResolver.PROXY
        if (!active || stoppingGeneration != SingboxController.activeRuntimeGeneration) {
            stoppingGeneration = null
        }
        val pending = MeowBoxService.pendingRuntimeMode()
        val starting = !active && (startQueued() || pending == RuntimeServiceModeResolver.VPN ||
            pending == RuntimeServiceModeResolver.PROXY)
        val tile = qsTile ?: return
        tile.state = if (active) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        tile.icon = Icon.createWithResource(this, R.drawable.ic_meow_status)
        tile.label = when {
            stoppingGeneration != null -> getString(R.string.quick_tile_stopping)
            starting -> getString(R.string.quick_tile_starting)
            active -> formatActiveLabel(readActiveTileLabel()) ?: TILE_LABEL
            else -> TILE_LABEL
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            tile.subtitle = getString(if (active) R.string.quick_tile_on else R.string.quick_tile_off)
        }
        tile.updateTile()
    }

    private fun formatActiveLabel(label: String?): String? {
        val normalized = label?.trim().orEmpty()
        if (normalized.isEmpty()) {
            return null
        }
        return if (normalized.length <= MAX_LABEL_LENGTH) {
            normalized
        } else {
            normalized.take(MAX_LABEL_LENGTH - 1).trimEnd() + "…"
        }
    }

    private fun readActiveTileLabel(): String? {
        SingboxController.networkTileLabel()?.let { return it }
        val persistedLabel = runCatching {
            val value = openFileInput(QUICK_TILE_LABEL_FILE).bufferedReader().use { it.readText() }
            value.trim().ifEmpty { null }
        }.getOrNull()
        if (persistedLabel != null) {
            return persistedLabel
        }

        val rawConfig = runCatching { MeowApplication.configFile.readText() }.getOrNull() ?: return null
        return runCatching {
            val root = JSONObject(rawConfig)
            val outbounds = root.optJSONArray("outbounds") ?: return@runCatching null
            for (index in 0 until outbounds.length()) {
                val outbound = outbounds.optJSONObject(index) ?: continue
                if (outbound.optString("type") != "selector" || outbound.optString("tag") != "select") {
                    continue
                }
                val selected = outbound.optString("default").trim()
                if (selected.isNotEmpty()) {
                    if (selected == "lowest") return@runCatching "Auto"
                    return@runCatching root.optJSONObject(NetworkServerProfile.TILE_LABELS_CONFIG_KEY)
                        ?.optString(selected)?.takeIf(String::isNotBlank)
                        ?: root.optJSONObject(NetworkServerProfile.LABELS_CONFIG_KEY)
                            ?.optString(selected)?.takeIf(String::isNotBlank)
                        ?: selected
                }
            }
            null
        }.getOrNull()
    }
}

// The tile may be unbound while Android shows its VPN consent dialog.
class QuickTileVpnPermissionActivity : ComponentActivity() {
    companion object {
        const val START_TOKEN = "quick_tile_permission_token"
    }

    private val consent = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        if (result.resultCode == RESULT_OK && VpnService.prepare(this) == null) startIfCurrent()
        finish()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState != null) return
        val request = VpnService.prepare(this)
        if (request == null) {
            startIfCurrent()
            finish()
        } else {
            consent.launch(request)
        }
    }

    private fun startIfCurrent() {
        val token = intent.getLongExtra(START_TOKEN, Long.MIN_VALUE)
        if (SingboxController.isStartTokenCurrent(token) &&
            !SingboxController.running && MeowBoxService.pendingRuntimeMode() == null &&
            MeowQuickSettingsTileService.configuredMode() == RuntimeServiceModeResolver.VPN
        ) {
            MeowQuickSettingsTileService.enqueueStart(this, RuntimeServiceModeResolver.VPN)
        }
    }
}
