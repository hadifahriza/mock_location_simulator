package com.hadifahriza.mock_location_simulator

import android.content.Context
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache

/**
 * The only activity. It renders the Flutter UI but does not own the Flutter
 * engine.
 *
 * The engine is created by [MockLocationApplication] and kept in
 * [FlutterEngineCache]. Because [shouldDestroyEngineWithHost] returns `false`,
 * the Dart simulation keeps running when this activity is destroyed (for
 * example when the user swipes the app away from Recents) as long as
 * [SimulationForegroundService] keeps the process alive.
 */
class MainActivity : FlutterActivity() {

    /** Returns the application-wide engine instead of creating a new one. */
    override fun provideFlutterEngine(context: Context): FlutterEngine? =
        FlutterEngineCache.getInstance().get(MockLocationApplication.ENGINE_ID)

    /** Keeps the engine (and the running simulation) alive after this activity finishes. */
    override fun shouldDestroyEngineWithHost(): Boolean = false
}
