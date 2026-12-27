package com.etonify.meow_client.singbox

import android.app.Service
import android.content.Intent
import android.os.IBinder

/** Owns one inbound-free sing-box instance for user-initiated offline URLTest. */
class MeowProbeService : Service() {
    private val boxServiceDelegate = lazy {
        MeowBoxService(this, MeowProxyPlatformInterface(this))
    }
    private val boxService by boxServiceDelegate

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val lease = intent?.getStringExtra(OfflineProbeLaunchLease.EXTRA)
        if (intent?.action == MeowBoxService.ACTION_START &&
            lease != null && !OfflineProbeLaunchLease.shared.isCurrent(lease)
        ) {
            // Flutter can acknowledge cancellation before Android delivers
            // startForegroundService's Intent. Do not start that older probe.
            if (!MeowBoxService.hasActiveRuntimeOwner("probe") &&
                MeowBoxService.pendingRuntimeMode() != "probe"
            ) {
                stopSelfResult(startId)
            }
            return START_NOT_STICKY
        }
        return boxService.onStartCommand(intent, startId)
    }

    override fun onBind(intent: Intent): IBinder? = null

    override fun onDestroy() {
        // A rejected late Intent never created a runtime owner.
        if (boxServiceDelegate.isInitialized()) boxService.onDestroy()
        super.onDestroy()
    }
}
