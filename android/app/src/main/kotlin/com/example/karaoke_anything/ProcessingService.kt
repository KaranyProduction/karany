package com.example.karaoke_anything

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * Keeps the process in the foreground while a song is processed, so Android
 * does not kill it when the user switches apps. The work itself runs in Dart;
 * this service only owns the notification and relays its cancel button.
 */
class ProcessingService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_CANCEL) {
            onCancel?.invoke()
            // Dart stops the service once the work has wound down.
            show(getString(R.string.processing_stopping), cancellable = false)
        } else {
            val status = intent?.getStringExtra(EXTRA_STATUS).orEmpty()
            val notification = build(status, cancellable = true)
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(NOTIFICATION_ID, notification, foregroundType())
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            running = this
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        if (running === this) running = null
        super.onDestroy()
    }

    private fun foregroundType(): Int = when {
        Build.VERSION.SDK_INT >= 35 -> ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROCESSING
        else -> ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
    }

    private fun show(status: String, cancellable: Boolean) {
        getSystemService(NotificationManager::class.java)
            .notify(NOTIFICATION_ID, build(status, cancellable))
    }

    private fun build(status: String, cancellable: Boolean): Notification {
        val manager = getSystemService(NotificationManager::class.java)
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID,
                    getString(R.string.processing_channel),
                    NotificationManager.IMPORTANCE_LOW
                )
            )
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE
        )
        builder
            .setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentTitle(getString(R.string.processing_title))
            .setContentText(status)
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setProgress(0, 0, true)
        if (Build.VERSION.SDK_INT >= 31) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        if (cancellable) {
            val cancel = PendingIntent.getService(
                this,
                1,
                Intent(this, ProcessingService::class.java).setAction(ACTION_CANCEL),
                PendingIntent.FLAG_IMMUTABLE
            )
            @Suppress("DEPRECATION")
            builder.addAction(0, getString(R.string.processing_cancel), cancel)
        }
        return builder.build()
    }

    companion object {
        private const val CHANNEL_ID = "processing"
        private const val NOTIFICATION_ID = 1
        private const val ACTION_CANCEL = "cancel"
        private const val EXTRA_STATUS = "status"

        /** Set by MainActivity to forward the notification's cancel button to Dart. */
        var onCancel: (() -> Unit)? = null

        private var running: ProcessingService? = null

        fun start(context: Context, status: String) {
            val intent = Intent(context, ProcessingService::class.java)
                .putExtra(EXTRA_STATUS, status)
            if (Build.VERSION.SDK_INT >= 26) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        /** Updates the text without restarting the service, which Android
         * forbids while the app is in the background. */
        fun update(status: String) {
            running?.show(status, cancellable = true)
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, ProcessingService::class.java))
        }
    }
}
