package com.hadifahriza.mock_location_simulator

import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * Platform channels shared with Dart. Names must match
 * `lib/data/platform/platform_channels.dart`.
 */
object PlatformChannels {
    const val MOCK_LOCATION = "mock_location_simulator/mock_location"
    const val BACKGROUND = "mock_location_simulator/background"
    const val BACKGROUND_EVENTS = "mock_location_simulator/background_events"

    /** Wires all three channels to [messenger]. Called once from [MockLocationApplication]. */
    fun register(context: Context, messenger: BinaryMessenger) {
        val appContext = context.applicationContext
        val controller = MockLocationController.get(appContext)

        MethodChannel(messenger, MOCK_LOCATION).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "getStatus" -> result.success(
                        mapOf(
                            "developerOptionsEnabled" to controller.isDeveloperOptionsEnabled(),
                            "isMockApp" to controller.isSelectedMockApp(),
                        )
                    )
                    "start" -> {
                        controller.start()
                        result.success(null)
                    }
                    "setLocation" -> {
                        controller.push(
                            lat = call.argument<Double>("lat")!!,
                            lng = call.argument<Double>("lng")!!,
                            bearing = call.argument<Double>("bearing") ?: 0.0,
                            speed = call.argument<Double>("speed") ?: 0.0,
                            accuracy = call.argument<Double>("accuracy") ?: 5.0,
                            altitude = call.argument<Double>("altitude") ?: 0.0,
                        )
                        result.success(null)
                    }
                    "stop" -> {
                        controller.stop()
                        result.success(null)
                    }
                    "openDeveloperOptions" -> {
                        openDeveloperOptions(appContext)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: SecurityException) {
                // Thrown by addTestProvider/setTestProviderLocation when this app
                // is not the selected mock location app in Developer Options.
                result.error("NOT_MOCK_APP", e.message, null)
            } catch (e: IllegalArgumentException) {
                // Unknown or not-yet-added provider, or an incomplete Location.
                result.error("PROVIDER_ERROR", e.message, null)
            } catch (e: IllegalStateException) {
                result.error("PROVIDER_ERROR", e.message, null)
            }
        }

        MethodChannel(messenger, BACKGROUND).setMethodCallHandler { call, result ->
            val title = call.argument<String>("title") ?: "Mock Location Simulator"
            val text = call.argument<String>("text") ?: ""
            when (call.method) {
                "startService" -> {
                    SimulationForegroundService.start(appContext, title, text)
                    result.success(null)
                }
                "updateNotification" -> {
                    SimulationNotifications.show(
                        appContext, title, text, call.argument<Boolean>("paused") ?: false
                    )
                    result.success(null)
                }
                "stopService" -> {
                    SimulationForegroundService.stop(appContext)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(messenger, BACKGROUND_EVENTS).setStreamHandler(ServiceEventBus)
    }

    /**
     * Opens Developer Options. Falls back to the main Settings screen on
     * devices where the developer screen is hidden or not exported.
     */
    private fun openDeveloperOptions(context: Context) {
        val dev = Intent(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            context.startActivity(dev)
        } catch (_: Exception) {
            context.startActivity(Intent(Settings.ACTION_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
    }
}

/**
 * Forwards notification button presses to Dart over the event channel.
 *
 * The service runs in the same process as the Flutter engine, so a simple
 * singleton is enough; no broadcast or IPC is needed.
 */
object ServiceEventBus : EventChannel.StreamHandler {
    private val main = Handler(Looper.getMainLooper())
    private var sink: EventChannel.EventSink? = null

    /** True when Dart is listening, i.e. the engine is alive and subscribed. */
    val hasListener: Boolean get() = sink != null

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    /** Sends [action] (`pause`, `resume` or `stop`) to Dart on the main thread. */
    fun emit(action: String) {
        main.post { sink?.success(action) }
    }
}
