package com.etonify.meow_client

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.util.Log

/** Keeps the process running while Flutter owns and verifies a single APK transfer. */
class UpdateDownloadService : Service() {
    companion object {
        const val CHANNEL = "meow_client/update_download"
        private const val NOTIFICATIONS = "etonify_updates"
        private const val NOTIFICATION_ID = 4817
        private const val LIMIT_MS = 30 * 60 * 1000L

        // All access is on the main looper. Even a cached APK can finish
        // before onStartCommand. Always promote a pending start before stopping.
        private var requested = false
        private var active: UpdateDownloadService? = null

        fun begin(context: Context) {
            context.startForegroundService(Intent(context, UpdateDownloadService::class.java))
            requested = true
        }

        fun end() {
            requested = false
            active?.finishDownload()
        }
    }

    private val handler = Handler(Looper.getMainLooper())
    private val deadline = Runnable { finishDownload() }
    private var lock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?) = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
            manager.createNotificationChannel(
                NotificationChannel(NOTIFICATIONS, getString(R.string.update_channel), NotificationManager.IMPORTANCE_LOW),
            )
            val open = PendingIntent.getActivity(
                this, NOTIFICATION_ID, Intent(this, MainActivity::class.java),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            val notification = Notification.Builder(this, NOTIFICATIONS)
                .setSmallIcon(R.drawable.ic_meow_status)
                .setContentTitle(getString(R.string.update_downloading))
                .setContentIntent(open)
                .setOngoing(true)
                .setProgress(0, 0, true)
                .setOnlyAlertOnce(true)
                .build()
            startForeground(NOTIFICATION_ID, notification)
            active = this
            if (!requested) {
                finishDownload()
                return START_NOT_STICKY
            }
            if (lock == null) {
                lock = (getSystemService(POWER_SERVICE) as PowerManager)
                    .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "Etonify:ApkDownload")
                    .apply { setReferenceCounted(false) }
            }
            lock?.acquire(LIMIT_MS)
            handler.removeCallbacks(deadline)
            handler.postDelayed(deadline, LIMIT_MS)
        } catch (error: RuntimeException) {
            Log.w("EtonifyUpdate", "Cannot protect APK download", error)
            finishDownload()
        }
        return START_NOT_STICKY
    }

    private fun release() {
        if (active === this) active = null
        handler.removeCallbacks(deadline)
        lock?.let { if (it.isHeld) it.release() }
        lock = null
    }

    private fun finishDownload() {
        release()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onTimeout(startId: Int, fgsType: Int) = finishDownload()

    override fun onDestroy() {
        release()
        super.onDestroy()
    }
}
