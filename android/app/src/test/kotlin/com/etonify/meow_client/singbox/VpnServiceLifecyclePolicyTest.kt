package com.etonify.meow_client.singbox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class VpnServiceLifecyclePolicyTest {
    @Test
    fun `APK replacement invalidates runtime state written before installation`() {
        assertFalse(VpnServiceLifecyclePolicy.isCurrentInstallationState(999L, 1_000L))
        assertTrue(VpnServiceLifecyclePolicy.isCurrentInstallationState(1_000L, 1_000L))
        assertTrue(VpnServiceLifecyclePolicy.isCurrentInstallationState(1_001L, 1_000L))
    }

    @Test
    fun `runtime is stopped only after native state and service owner are released`() {
        assertTrue(
            VpnServiceLifecyclePolicy.runtimeFullyStopped(
                runtimeRunning = false,
                activeRuntimeOwner = false,
            ),
        )
        assertFalse(
            VpnServiceLifecyclePolicy.runtimeFullyStopped(
                runtimeRunning = true,
                activeRuntimeOwner = false,
            ),
        )
        assertFalse(
            VpnServiceLifecyclePolicy.runtimeFullyStopped(
                runtimeRunning = false,
                activeRuntimeOwner = true,
            ),
        )
    }

    @Test
    fun `active VPN runtime survives task removal`() {
        assertEquals(
            VpnTaskRemovalAction.KEEP_RUNTIME,
            VpnServiceLifecyclePolicy.taskRemovalAction(
                runtimeRunning = true,
                activeRuntimeOwner = true,
            ),
        )
    }

    @Test
    fun `removing previous app task does not stop a pending VPN start`() {
        assertEquals(
            VpnTaskRemovalAction.KEEP_STARTING_RUNTIME,
            VpnServiceLifecyclePolicy.taskRemovalAction(
                runtimeRunning = false,
                activeRuntimeOwner = false,
                startRequested = true,
            ),
        )
    }

    @Test
    fun `stale service stops when native runtime is not running`() {
        assertEquals(
            VpnTaskRemovalAction.STOP_LINGERING_SERVICE,
            VpnServiceLifecyclePolicy.taskRemovalAction(
                runtimeRunning = false,
                activeRuntimeOwner = true,
            ),
        )
    }

    @Test
    fun `task removal keeps a requested VPN during a native transition`() {
        assertEquals(
            VpnTaskRemovalAction.KEEP_RUNTIME,
            VpnServiceLifecyclePolicy.taskRemovalAction(
                runtimeRunning = false,
                activeRuntimeOwner = true,
                vpnRequested = true,
            ),
        )
    }

    @Test
    fun `service without VPN runtime ownership stops on task removal`() {
        assertEquals(
            VpnTaskRemovalAction.STOP_LINGERING_SERVICE,
            VpnServiceLifecyclePolicy.taskRemovalAction(
                runtimeRunning = true,
                activeRuntimeOwner = false,
            ),
        )
    }

    @Test
    fun `destroy preserves only a requested VPN after its task was removed`() {
        assertTrue(
            VpnServiceLifecyclePolicy.shouldPreserveVpnIntentOnDestroy(
                taskRemoved = true,
                vpnRequested = true,
            ),
        )
        assertFalse(
            VpnServiceLifecyclePolicy.shouldPreserveVpnIntentOnDestroy(
                taskRemoved = true,
                vpnRequested = false,
            ),
        )
        assertFalse(
            VpnServiceLifecyclePolicy.shouldPreserveVpnIntentOnDestroy(
                taskRemoved = false,
                vpnRequested = true,
            ),
        )
    }

    @Test
    fun `hung native stop triggers force stop only for the stale owning service`() {
        assertTrue(
            VpnServiceLifecyclePolicy.shouldForceStopServiceAfterTimeout(
                runtimeRunning = true,
                activeRuntimeOwner = true,
                freshRuntimeIntent = false,
            ),
        )
        assertFalse(
            VpnServiceLifecyclePolicy.shouldForceStopServiceAfterTimeout(
                runtimeRunning = false,
                activeRuntimeOwner = true,
                freshRuntimeIntent = false,
            ),
        )
        assertFalse(
            VpnServiceLifecyclePolicy.shouldForceStopServiceAfterTimeout(
                runtimeRunning = true,
                activeRuntimeOwner = false,
                freshRuntimeIntent = false,
            ),
        )
        assertFalse(
            VpnServiceLifecyclePolicy.shouldForceStopServiceAfterTimeout(
                runtimeRunning = true,
                activeRuntimeOwner = true,
                freshRuntimeIntent = true,
            ),
        )
    }

    @Suppress("DEPRECATION")
    @Test
    fun `hung native stop terminates only the stale owning process`() {
        assertTrue(
            VpnServiceLifecyclePolicy.shouldTerminateProcessAfterStopTimeout(
                runtimeRunning = true,
                activeRuntimeOwner = true,
                freshRuntimeIntent = false,
            ),
        )
        assertFalse(
            VpnServiceLifecyclePolicy.shouldTerminateProcessAfterStopTimeout(
                runtimeRunning = false,
                activeRuntimeOwner = true,
                freshRuntimeIntent = false,
            ),
        )
        assertFalse(
            VpnServiceLifecyclePolicy.shouldTerminateProcessAfterStopTimeout(
                runtimeRunning = true,
                activeRuntimeOwner = false,
                freshRuntimeIntent = false,
            ),
        )
        assertFalse(
            VpnServiceLifecyclePolicy.shouldTerminateProcessAfterStopTimeout(
                runtimeRunning = true,
                activeRuntimeOwner = true,
                freshRuntimeIntent = true,
            ),
        )
    }
}
