package com.hadifahriza.mock_location_simulator

import android.app.Application
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor

/**
 * Creates the Flutter engine once per process and caches it.
 *
 * Owning the engine here, rather than in [MainActivity], ties the lifetime of
 * the Dart isolate (and therefore of the simulation timer) to the process
 * instead of to the activity. The foreground service keeps the process alive,
 * so the simulation survives the screen turning off and the activity being
 * destroyed.
 */
class MockLocationApplication : Application() {

    companion object {
        /** Key of the cached engine in [FlutterEngineCache]. */
        const val ENGINE_ID = "mock_location_main_engine"
    }

    override fun onCreate() {
        super.onCreate()
        // The constructor also registers every pub plugin (geolocator, file_picker, ...).
        val engine = FlutterEngine(this)
        // Register our channels before Dart starts so the first call from
        // main() never races a missing handler.
        PlatformChannels.register(this, engine.dartExecutor.binaryMessenger)
        engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        FlutterEngineCache.getInstance().put(ENGINE_ID, engine)
    }
}
