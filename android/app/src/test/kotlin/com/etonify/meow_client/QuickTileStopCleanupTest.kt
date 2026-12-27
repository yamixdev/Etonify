package com.etonify.meow_client

import android.content.Intent
import android.os.Looper
import android.service.quicksettings.Tile
import com.etonify.meow_client.singbox.MeowBoxService
import com.etonify.meow_client.singbox.MeowVpnService
import com.etonify.meow_client.singbox.SingboxController
import java.time.Duration
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.LooperMode
import org.robolectric.shadows.ShadowProcess
import org.robolectric.shadows.ShadowVpnService
import org.robolectric.util.ReflectionHelpers

@RunWith(RobolectricTestRunner::class)
@Config(application = MeowApplication::class, sdk = [28], manifest = Config.NONE)
@LooperMode(LooperMode.Mode.PAUSED)
class QuickTileStopCleanupTest {
    private lateinit var tile: MeowQuickSettingsTileService

    @Before
    fun setUp() {
        ShadowProcess.setPid(12_345)
        tile = Robolectric.buildService(MeowQuickSettingsTileService::class.java).create().get()
        MeowApplication.clearRuntimeIntent()
        MeowApplication.clearServiceState()
        ReflectionHelpers.setField(SingboxController, "running", false)
        ReflectionHelpers.setField(SingboxController, "serviceMode", "")
    }

    @Test
    fun refreshRequestsSurviveDetachedTilesAndChangesDuringUnbind() {
        var requests = 0
        val refresh = QuickTileRefresh { requests++ }
        refresh.request()
        assertEquals(1, requests)
        refresh.onListening()
        refresh.request()
        assertEquals(2, requests)
        refresh.onStopped()
        assertEquals(3, requests)
        refresh.onListening()
        refresh.onStopped()
        assertEquals(3, requests)
    }

    @Test
    fun activeTileTracksConfirmedChangesAcrossListeningWindows() {
        tile.onStartListening()
        val state = requireNotNull(tile.qsTile)
        assertEquals(Tile.STATE_INACTIVE, state.state)
        for (mode in listOf("vpn", "proxy", "probe", "vpn")) {
            tile.onStopListening()
            ReflectionHelpers.setField(SingboxController, "serviceMode", mode)
            ReflectionHelpers.setField(SingboxController, "running", true)
            MeowQuickSettingsTileService.requestRefresh(tile)
            shadowOf(Looper.getMainLooper()).idle()
            tile.onStartListening()
            assertEquals(if (mode == "probe") Tile.STATE_INACTIVE else Tile.STATE_ACTIVE, state.state)
        }
        tile.onStopListening()
        ReflectionHelpers.setField(SingboxController, "running", false)
        MeowQuickSettingsTileService.requestRefresh(tile)
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals(Tile.STATE_ACTIVE, state.state)
        tile.onStartListening()
        assertEquals(Tile.STATE_INACTIVE, state.state)
        tile.onStopListening()
    }

    @Test
    @Config(sdk = [33])
    fun stoppedTileClearsHighlightAndSubtitleAfterEachStopSource() {
        for (source in listOf("notification", "client", "tile")) {
            ReflectionHelpers.setField(SingboxController, "serviceMode", "vpn")
            ReflectionHelpers.setField(SingboxController, "running", true)
            tile.onStartListening()
            val state = requireNotNull(tile.qsTile)
            assertEquals(Tile.STATE_ACTIVE, state.state)
            assertEquals(tile.getString(R.string.quick_tile_on), state.subtitle)
            tile.onStopListening()
            when (source) {
                "notification" -> SingboxController.recordExternalStop("notification_stop")
                "tile" -> tile.onClick()
            }
            // Both the client and the notification ultimately report the
            // completed stop here. Rebind only after the runtime has stopped.
            SingboxController.setRunning(false)
            shadowOf(Looper.getMainLooper()).idle()
            tile.onStartListening()
            assertEquals(Tile.STATE_INACTIVE, state.state)
            assertEquals(tile.getString(R.string.quick_tile_off), state.subtitle)
            assertEquals("Etonify", state.label)
            tile.onStopListening()
        }
    }

    @Test
    fun secondTapCancelsQueuedStartBeforeAndroidDispatch() {
        MeowApplication.configFile.writeText("""{"inbounds":[{"type":"tun"}]}""")
        ShadowVpnService.setPrepareResult(null)
        tile.onStartListening()
        tile.onClick()
        shadowOf(Looper.getMainLooper()).idle()
        tile.onStopListening()
        tile.onStartListening()
        val queued = requireNotNull(shadowOf(MeowApplication.application).nextStartedService)
        assertEquals(MeowBoxService.ACTION_START, queued.action)
        val revision = queued.getLongExtra(MeowBoxService.EXTRA_EXPECTED_EXTERNAL_STOP_REVISION, -1)
        assertEquals(SingboxController.externalStopRevision, revision)
        val state = requireNotNull(tile.qsTile)
        assertEquals(Tile.STATE_INACTIVE, state.state)
        assertEquals(tile.getString(R.string.quick_tile_starting), state.label)
        tile.onClick()
        assertFalse(SingboxController.externalStopRevision == revision)
        shadowOf(Looper.getMainLooper()).idle()
        tile.onStopListening()
        tile.onStartListening()
        assertEquals(Tile.STATE_INACTIVE, state.state)
        assertEquals("Etonify", state.label)
        assertNull(shadowOf(MeowApplication.application).nextStartedService)
        tile.onStopListening()
    }

    @Test
    fun consentOnlyStartsTheCurrentVpnRequest() {
        MeowApplication.configFile.writeText("""{"inbounds":[{"type":"tun"}]}""")
        ShadowVpnService.setPrepareResult(null)
        fun complete(token: Long) {
            val intent = Intent(MeowApplication.application, QuickTileVpnPermissionActivity::class.java)
                .putExtra(QuickTileVpnPermissionActivity.START_TOKEN, token)
            Robolectric.buildActivity(QuickTileVpnPermissionActivity::class.java, intent).create().destroy()
        }
        val stale = SingboxController.nextStartToken("permission_request")
        SingboxController.recordExternalStop("permission_cancelled")
        complete(stale)
        assertNull(shadowOf(MeowApplication.application).nextStartedService)
        complete(SingboxController.nextStartToken("permission_request"))
        val started = requireNotNull(shadowOf(MeowApplication.application).nextStartedService)
        assertEquals(MeowVpnService::class.java.name, started.component?.className)
        assertEquals(MeowBoxService.ACTION_START, started.action)
    }

    @Test
    fun `recorded VPN state is not a running tile state`() {
        ReflectionHelpers.setField(SingboxController, "serviceMode", "vpn")
        MeowApplication.writeServiceState("vpn")

        assertNull(SingboxController.confirmedRuntimeMode())

        ReflectionHelpers.setField(SingboxController, "running", true)
        assertEquals("vpn", SingboxController.confirmedRuntimeMode())
        ReflectionHelpers.setField(SingboxController, "running", false)
        assertNull(SingboxController.confirmedRuntimeMode())
    }

    @Test
    fun `old stop callback preserves a newer start waiting for network`() {
        stopFromTile()
        val token = SingboxController.nextStartToken("test_start_waiting_for_network")
        SingboxController.writeIntentForStartToken(token, "vpn", "test_start_waiting_for_network")
        MeowApplication.writeServiceState("vpn")
        val newIntent = MeowApplication.readRuntimeIntent()
        assertNotNull(newIntent)
        assertNotNull(MeowApplication.readServiceState())

        runCleanup()

        assertFalse(SingboxController.running)
        assertEquals(newIntent, MeowApplication.readRuntimeIntent())
        assertNotNull(MeowApplication.readServiceState())
        assertNull(shadowOf(MeowApplication.application).nextStoppedService)
    }

    @Test
    fun `old stop callback preserves a newer start before it writes intent`() {
        stopFromTile()
        SingboxController.nextStartToken("test_start_queued")
        MeowApplication.writeServiceState("vpn")
        assertNotNull(MeowApplication.readServiceState())

        runCleanup()

        assertNotNull(MeowApplication.readServiceState())
        assertNull(shadowOf(MeowApplication.application).nextStoppedService)
    }

    @Test
    fun `old stop callback preserves a tile start still queued in Android`() {
        stopFromTile()
        ReflectionHelpers.callInstanceMethod<Void>(
            tile,
            "startRuntimeService",
            ReflectionHelpers.ClassParameter.from(String::class.java, "vpn"),
        )
        MeowApplication.writeServiceState("vpn")
        assertNotNull(MeowApplication.readServiceState())

        runCleanup()

        assertNotNull(MeowApplication.readServiceState())
        assertNull(shadowOf(MeowApplication.application).nextStoppedService)
    }

    @Test
    fun `old stop callback preserves an activity start before Android dispatch`() {
        stopFromTile()
        val activity = Robolectric.buildActivity(MainActivity::class.java).get()
        ReflectionHelpers.callInstanceMethod<Intent>(
            activity,
            "runtimeStartIntent",
            ReflectionHelpers.ClassParameter.from(Class::class.java, MeowVpnService::class.java),
            ReflectionHelpers.ClassParameter.from(Long::class.javaObjectType, null),
        )
        MeowApplication.writeServiceState("vpn")
        assertNotNull(MeowApplication.readServiceState())

        runCleanup()

        assertNotNull(MeowApplication.readServiceState())
        assertNull(shadowOf(MeowApplication.application).nextStoppedService)
    }

    @Test
    fun `stopped runtime without a newer start is cleaned up`() {
        MeowApplication.writeServiceState("vpn")
        MeowApplication.writeRuntimeIntent("vpn", "old_start")
        assertNotNull(MeowApplication.readServiceState())
        assertNotNull(MeowApplication.readRuntimeIntent())
        stopFromTile()

        runCleanup()

        assertNull(shadowOf(MeowApplication.application).nextStartedService)
        assertNull(MeowApplication.readRuntimeIntent())
        assertNull(MeowApplication.readServiceState())
        val stopped = generateSequence { shadowOf(MeowApplication.application).nextStoppedService }
            .map { it.component!!.className.substringAfterLast('.') }.toList()
        assertEquals(listOf("MeowVpnService", "MeowProxyService", "MeowProbeService"), stopped)
    }

    private fun stopFromTile() {
        ReflectionHelpers.callInstanceMethod<Void>(tile, "stopRuntime")
    }

    private fun runCleanup() {
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(1_200L))
    }
}
