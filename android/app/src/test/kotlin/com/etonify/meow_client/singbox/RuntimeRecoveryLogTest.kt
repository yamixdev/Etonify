package com.etonify.meow_client.singbox

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RuntimeRecoveryLogTest {
    @Test
    fun backgroundFilterKeepsMessagesUsedByFlutterRecovery() {
        assertTrue(isRuntimeRecoveryLog("WARN: No Available Network Interface"))
        assertTrue(isRuntimeRecoveryLog("INFO: no usable network interface"))
        assertTrue(isRuntimeRecoveryLog("default interface changed error=no_interface"))
        assertTrue(isRuntimeRecoveryLog("dial wlan0 (17): network is unreachable"))
        assertTrue(isRuntimeRecoveryLog("dial rmnet_data0 (30): no route to host"))
        assertFalse(isRuntimeRecoveryLog("dial wlan0 (17): connection refused"))
        assertFalse(isRuntimeRecoveryLog("DEBUG: DNS exchange completed"))
    }
}
