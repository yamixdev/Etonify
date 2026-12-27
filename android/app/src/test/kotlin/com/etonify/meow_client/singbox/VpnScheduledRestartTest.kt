package com.etonify.meow_client.singbox

import android.app.AlarmManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import com.etonify.meow_client.MeowApplication
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowProcess
import org.robolectric.util.ReflectionHelpers
import java.util.concurrent.CountDownLatch
import java.util.concurrent.ExecutorService
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import java.nio.file.FileSystems
import java.nio.file.StandardWatchEventKinds

@RunWith(RobolectricTestRunner::class)
@Config(application = MeowApplication::class, sdk = [28], manifest = Config.NONE)
class VpnScheduledRestartTest {
    @Test
    fun `status cannot attach the previous traffic sample to a newly published generation`() {
        val controller = SingboxController
        try {
            ReflectionHelpers.setField(controller, "running", true)
            ReflectionHelpers.setField(controller, "activeRuntimeGeneration", 7L)
            ReflectionHelpers.setField(controller, "statusRuntimeGeneration", 7L)
            ReflectionHelpers.setField(controller, "downlinkTotal", 1234L)
            ReflectionHelpers.setField(controller, "trafficAvailable", true)
            val before = controller.runtimeStatusSnapshot(true)

            // markServiceStarted has assigned the generation, but setRunning
            // has not yet reset the old status counters.
            ReflectionHelpers.setField(controller, "activeRuntimeGeneration", 8L)
            val during = controller.runtimeStatusSnapshot(true)
            assertEquals(7L, before["runtimeGeneration"])
            assertEquals(1234L, before["downlinkTotal"])
            assertEquals(true, before["trafficAvailable"])
            assertEquals(8L, during["runtimeGeneration"])
            assertEquals(0L, during["downlinkTotal"])
            assertEquals(false, during["trafficAvailable"])
        } finally {
            ReflectionHelpers.setField(controller, "activeRuntimeGeneration", 0L)
            controller.setRunning(false)
        }
    }

    @Test
    fun `stop invalidates handover recovery before queued native shutdown`() {
        withBlockedBox { _, box, _, _ ->
            val gate = ReflectionHelpers.getField<NetworkHandoverProbeGate>(box, "networkHandoverProbeGate")
            val probe = gate.replace()
            box.requestStop("test_manual_stop")
            assertFalse("delayed health result must not revive a stopping VPN", gate.isCurrent(probe))
        }
    }

    @Test
    fun `notification stop invalidates handover before queued shutdown`() {
        withBlockedBox { _, box, _, _ ->
            val gate = ReflectionHelpers.getField<NetworkHandoverProbeGate>(box, "networkHandoverProbeGate")
            val probe = gate.replace()
            box.onStartCommand(Intent().setAction(MeowBoxService.ACTION_STOP), 1)
            assertFalse(gate.isCurrent(probe))
        }
    }

    @Test
    fun `platform stop invalidates handover before queued shutdown`() {
        withBlockedBox { _, box, _, _ ->
            val gate = ReflectionHelpers.getField<NetworkHandoverProbeGate>(box, "networkHandoverProbeGate")
            val probe = gate.replace()
            box.serviceStop()
            assertFalse(gate.isCurrent(probe))
        }
    }

    @Test
    fun `external stop snapshots retain their coherent state and intent epochs`() {
        SingboxController.setRunning(false)
        val before = SingboxController.runtimeStateSnapshot()
        val revision = before["externalStopRevision"] as Long
        val stateRevision = before["runtimeStateRevision"] as Long

        SingboxController.recordExternalStop("test_snapshot_stop")
        val stopped = SingboxController.runtimeStateSnapshot()

        assertEquals(revision, before["externalStopRevision"])
        assertEquals(stateRevision, before["runtimeStateRevision"])
        assertEquals(revision + 1L, stopped["externalStopRevision"])
        assertEquals(stateRevision + 1L, stopped["runtimeStateRevision"])
        assertEquals(false, stopped["running"])
        assertEquals("", stopped["mode"])
        assertEquals(false, stopped["runtimeIntentFresh"])
    }

    @Test
    fun `external stop invalidates pending start token and only accepts the newer revision`() {
        withBlockedBox { service, box, _, _ ->
            MeowApplication.writeRuntimeIntent("vpn", "test_start")
            val oldRevision = SingboxController.externalStopRevision
            val oldToken = SingboxController.nextStartToken("test_pending_start")

            SingboxController.recordExternalStop("notification_stop")

            assertEquals(oldRevision + 1L, SingboxController.externalStopRevision)
            assertEquals(null, MeowApplication.readRuntimeIntent())
            assertEquals(false, SingboxController.writeIntentForStartToken(oldToken, "vpn", "late_start"))
            assertEquals(null, MeowApplication.readRuntimeIntent())
            assertEquals(Service.START_NOT_STICKY, box.onStartCommand(
                Intent(service, MeowVpnService::class.java).setAction(MeowBoxService.ACTION_START)
                    .putExtra("expected_external_stop_revision", oldRevision),
                1,
            ))
            assertEquals(Service.START_STICKY, box.onStartCommand(
                Intent(service, MeowVpnService::class.java).setAction(MeowBoxService.ACTION_START)
                    .putExtra("expected_external_stop_revision", oldRevision + 1L),
                2,
            ))
        }
    }

    @Test
    fun `late Dart start carrying an obsolete stop revision is rejected before queuing`() {
        withBlockedBox { service, box, _, _ ->
            MeowApplication.clearRuntimeIntent()
            for (action in listOf(MeowBoxService.ACTION_START, MeowBoxService.ACTION_RESTART_CORE, MeowBoxService.ACTION_RELOAD)) {
                val result = box.onStartCommand(
                    Intent(service, MeowVpnService::class.java)
                        .setAction(action)
                        .putExtra("expected_external_stop_revision", -1L),
                    1,
                )
                assertEquals(Service.START_NOT_STICKY, result)
            }
            assertEquals(null, MeowApplication.readRuntimeIntent())
        }
    }

    @Test
    fun `explicit stop cancels the one shot foreground restart alarm`() {
        val context = MeowApplication.application
        val pending = PendingIntent.getForegroundService(
            context, 1,
            Intent(context, MeowVpnService::class.java).setAction(MeowBoxService.ACTION_START),
            PendingIntent.FLAG_CANCEL_CURRENT or PendingIntent.FLAG_ONE_SHOT or PendingIntent.FLAG_IMMUTABLE,
        )
        val alarm = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        alarm.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, 1_000L, pending)

        MeowVpnService.cancelScheduledRestart(context, "test_explicit_stop")

        assertTrue(shadowOf(alarm).scheduledAlarms.isEmpty())
        assertTrue(shadowOf(pending).isCanceled)
    }

    @Test
    fun `delivered recovery start cannot recreate cleared user intent`() {
        withBlockedBox { service, box, _, _ ->
            MeowApplication.clearRuntimeIntent()
            val result = box.onStartCommand(
                Intent(service, MeowVpnService::class.java)
                    .setAction(MeowBoxService.ACTION_START)
                    .putExtra("scheduled_restart", true),
                1,
            )

            assertEquals(Service.START_NOT_STICKY, result)
            assertEquals(null, MeowApplication.readRuntimeIntent())
        }
    }

    @Test
    fun `task recovery alarm does not replace a pending VPN start`() {
        withBlockedBox { service, box, _, _ ->
            MeowApplication.configFile.writeText("{}")
            MeowApplication.clearRuntimeIntent()
            val start = Intent(service, MeowVpnService::class.java).setAction(MeowBoxService.ACTION_START)
            assertEquals(Service.START_STICKY, box.onStartCommand(start, 1))
            val request = ReflectionHelpers.getField<AtomicReference<*>>(box, "startRequest")
            val original = request.get()

            assertEquals(Service.START_STICKY, box.onStartCommand(
                Intent(start).putExtra(MeowBoxService.EXTRA_SCHEDULED_RESTART, true),
                2,
            ))
            assertSame(original, request.get())
        }
    }

    @Test
    fun `ordinary user and tile starts remain accepted without an existing runtime intent`() {
        for (tileStart in listOf(false, true)) {
            withBlockedBox { service, box, _, _ ->
                MeowApplication.clearRuntimeIntent()
                assertEquals(Service.START_STICKY, box.onStartCommand(
                    Intent(service, MeowVpnService::class.java)
                        .setAction(MeowBoxService.ACTION_START)
                        .putExtra(MeowBoxService.EXTRA_TILE_START, tileStart),
                    1,
                ))
            }
        }
    }

    @Test
    fun `queued scheduled recovery rechecks runtime intent before starting`() {
        withBlockedBox { service, box, executor, release ->
            MeowApplication.configFile.writeText("{}")
            ShadowProcess.setPid(1234)
            MeowApplication.writeRuntimeIntent("vpn", "test_running")
            assertEquals(Service.START_STICKY, box.onStartCommand(
                Intent(service, MeowVpnService::class.java)
                    .setAction(MeowBoxService.ACTION_START)
                    .putExtra("scheduled_restart", true),
                1,
            ))
            MeowApplication.clearRuntimeIntent()
            FileSystems.getDefault().newWatchService().use { watcher ->
                MeowApplication.runtimeIntentFile.parentFile!!.toPath()
                    .register(watcher, StandardWatchEventKinds.ENTRY_CREATE)
                release.countDown()
                executor.submit {}.get(5, TimeUnit.SECONDS)
                val created = watcher.poll(500, TimeUnit.MILLISECONDS)?.pollEvents().orEmpty()
                    .map { it.context().toString() }
                assertTrue("recovery must not recreate desired runtime state", MeowApplication.runtimeIntentFile.name !in created)
            }
        }
    }

    private fun withBlockedBox(
        block: (MeowVpnService, MeowBoxService, ExecutorService, CountDownLatch) -> Unit,
    ) {
        val service = Robolectric.buildService(MeowVpnService::class.java).get()
        val box = MeowBoxService(service, MeowVpnPlatformInterface(service))
        val executor = ReflectionHelpers.getField<ExecutorService>(box, "executor")
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)
        executor.execute {
            entered.countDown()
            release.await(10, TimeUnit.SECONDS)
        }
        assertTrue(entered.await(5, TimeUnit.SECONDS))
        try {
            block(service, box, executor, release)
        } finally {
            box.onDestroy()
            release.countDown()
            assertTrue(executor.awaitTermination(10, TimeUnit.SECONDS))
        }
    }
}
