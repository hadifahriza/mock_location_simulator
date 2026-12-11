package com.hadifahriza.mock_location_simulator

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat

/** Builds and updates the persistent simulation notification. */
object SimulationNotifications {
    const val CHANNEL_ID = "simulation_status"
    const val NOTIFICATION_ID = 4711

    /** Creates the low-importance channel (no sound) on Android 8+. Idempotent. */
    private fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(NotificationManager::class.java)
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Simulation status",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "Shows the running route simulation and its controls."
            setShowBadge(false)
        }
        manager.createNotificationChannel(channel)
    }

    /**
     * Builds the notification. [paused] decides whether the first action is
     * Pause or Resume.
     */
    fun build(context: Context, title: String, text: String, paused: Boolean): Notification {
        ensureChannel(context)
        val open = PendingIntent.getActivity(
            context,
            0,
            Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val toggle = if (paused) {
            NotificationCompat.Action(0, "Resume", serviceIntent(context, SimulationForegroundService.ACTION_RESUME, 1))
        } else {
            NotificationCompat.Action(0, "Pause", serviceIntent(context, SimulationForegroundService.ACTION_PAUSE, 2))
        }
        val stop = NotificationCompat.Action(0, "Stop", serviceIntent(context, SimulationForegroundService.ACTION_STOP, 3))

        return NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_simulation)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .addAction(toggle)
            .addAction(stop)
            .build()
    }

    /**
     * Replaces the visible notification. Skipped silently when the user has
     * denied POST_NOTIFICATIONS on Android 13+; the service keeps running
     * either way.
     */
    fun show(context: Context, title: String, text: String, paused: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        NotificationManagerCompat.from(context).notify(NOTIFICATION_ID, build(context, title, text, paused))
    }

    private fun serviceIntent(context: Context, action: String, requestCode: Int): PendingIntent =
        PendingIntent.getService(
            context,
            requestCode,
            Intent(context, SimulationForegroundService::class.java).setAction(action),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
}
