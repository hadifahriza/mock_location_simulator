package com.hadifahriza.mock_location_simulator

import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

/**
 * Foreground service that keeps the app process, and therefore the Dart
 * simulation in the cached Flutter engine, alive while a simulation runs.
 *
 * It does not compute positions itself. Its jobs are:
 * - show the persistent notification with Pause/Resume/Stop actions;
 * - hold a partial wake lock so the CPU keeps ticking with the screen off;
 * - forward notification actions to Dart through [ServiceEventBus].
 *
 * The service type is `location` (see AndroidManifest.xml), which Android 14+
 * requires for a service that works with location, and which exempts the
 * process from background location throttling.
 */
class SimulationForegroundService : Service() {

    companion object {
        const val ACTION_START = "com.hadifahriza.mock_location_simulator.action.START"
        const val ACTION_PAUSE = "com.hadifahriza.mock_location_simulator.action.PAUSE"
        const val ACTION_RESUME = "com.hadifahriza.mock_location_simulator.action.RESUME"
        const val ACTION_STOP = "com.hadifahriza.mock_location_simulator.action.STOP"
        const val EXTRA_TITLE = "title"
        const val EXTRA_TEXT = "text"

        /** Upper bound for the wake lock so a bug can never drain the battery forever. */
        private const val WAKE_LOCK_TIMEOUT_MS = 12L * 60 * 60 * 1000

        /** Starts the service in the foreground. Call while the app is visible. */
        fun start(context: Context, title: String, text: String) {
            val intent = Intent(context, SimulationForegroundService::class.java)
                .setAction(ACTION_START)
                .putExtra(EXTRA_TITLE, title)
                .putExtra(EXTRA_TEXT, text)
            ContextCompat.startForegroundService(context, intent)
        }

        /** Stops the service; [onDestroy] releases the wake lock and notification. */
        fun stop(context: Context) {
            context.stopService(Intent(context, SimulationForegroundService::class.java))
        }
    }

    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START -> {
                val title = intent.getStringExtra(EXTRA_TITLE) ?: getString(R.string.app_name)
                val text = intent.getStringExtra(EXTRA_TEXT) ?: ""
                goForeground(title, text)
                acquireWakeLock()
            }
            ACTION_PAUSE -> ServiceEventBus.emit("pause")
            ACTION_RESUME -> ServiceEventBus.emit("resume")
            ACTION_STOP -> {
                if (ServiceEventBus.hasListener) {
                    // Dart stops the engine, removes providers and then calls stopService.
                    ServiceEventBus.emit("stop")
                } else {
                    // No Dart listener (engine gone): clean up here so no fake
                    // provider is left behind.
                    MockLocationController.get(this).stop()
                    stopSelf()
                }
            }
            null -> {
                // Restarted by the system after the process was killed. The
                // simulation state lives in Dart, which restores it on the
                // next app launch, so there is nothing to drive here.
                MockLocationController.get(this).stop()
                stopSelf()
            }
        }
        // Do not let the system recreate us: without the Dart engine the
        // service would only show a stale notification.
        return START_NOT_STICKY
    }

    private fun goForeground(title: String, text: String) {
        val notification = SimulationNotifications.build(this, title, text, paused = false)
        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION
        } else {
            0
        }
        ServiceCompat.startForeground(this, SimulationNotifications.NOTIFICATION_ID, notification, type)
    }

    /**
     * Holds a partial wake lock (CPU only, screen may turn off) for as long as
     * the service runs. Released in [onDestroy].
     */
    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "MockLocationSimulator:simulation").apply {
            setReferenceCounted(false)
            acquire(WAKE_LOCK_TIMEOUT_MS)
        }
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // Intentionally keep running: the engine is cached in the Application,
        // so swiping the app away from Recents must not stop the simulation.
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }
}
