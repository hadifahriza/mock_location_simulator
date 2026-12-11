package com.hadifahriza.mock_location_simulator

import android.app.AppOpsManager
import android.content.Context
import android.location.Criteria
import android.location.Location
import android.location.LocationManager
import android.location.provider.ProviderProperties
import android.os.Build
import android.os.Process
import android.os.SystemClock
import android.provider.Settings

/**
 * Registers test location providers and pushes fake fixes into them using
 * the `LocationManager` test-provider API.
 *
 * Android only accepts these calls from the app chosen in Developer Options >
 * "Select mock location app"; otherwise they throw [SecurityException], which
 * the channel turns into a `NOT_MOCK_APP` error for Dart.
 *
 * Both the GPS and network providers are mocked. Apps that use the fused
 * provider (Google Play services) derive their location from these, and apps
 * that read a single provider directly also see the fake position.
 */
class MockLocationController private constructor(private val context: Context) {

    companion object {
        @Volatile
        private var instance: MockLocationController? = null

        /** Process-wide instance, shared by the channel and the service. */
        fun get(context: Context): MockLocationController =
            instance ?: synchronized(this) {
                instance ?: MockLocationController(context.applicationContext).also { instance = it }
            }

        private val PROVIDERS = listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER)
    }

    private val locationManager =
        context.getSystemService(Context.LOCATION_SERVICE) as LocationManager

    /** Providers successfully added by [start] and not yet removed. */
    private val active = linkedSetOf<String>()

    /** Whether the user switched on Developer Options. */
    fun isDeveloperOptionsEnabled(): Boolean =
        Settings.Global.getInt(
            context.contentResolver,
            Settings.Global.DEVELOPMENT_SETTINGS_ENABLED,
            0,
        ) != 0

    /**
     * Whether this app is the selected mock location app.
     *
     * The selection is stored as the `android:mock_location` app-op, so we
     * read the op instead of probing with a test provider.
     */
    fun isSelectedMockApp(): Boolean {
        val ops = context.getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ops.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_MOCK_LOCATION, Process.myUid(), context.packageName)
        } else {
            @Suppress("DEPRECATION")
            ops.checkOpNoThrow(AppOpsManager.OPSTR_MOCK_LOCATION, Process.myUid(), context.packageName)
        }
        return mode == AppOpsManager.MODE_ALLOWED
    }

    /**
     * Adds and enables the GPS and network test providers.
     *
     * @throws SecurityException if this app is not the selected mock location app.
     */
    @Synchronized
    fun start() {
        for (name in PROVIDERS) {
            // A provider left over from a crash makes addTestProvider fail on
            // some versions, so remove any stale one first.
            try {
                locationManager.removeTestProvider(name)
            } catch (_: IllegalArgumentException) {
                // Not registered: nothing to clean up.
            }
            addTestProvider(name)
            locationManager.setTestProviderEnabled(name, true)
            active += name
        }
    }

    private fun addTestProvider(name: String) {
        val isGps = name == LocationManager.GPS_PROVIDER
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val props = ProviderProperties.Builder()
                .setHasNetworkRequirement(!isGps)
                .setHasSatelliteRequirement(isGps)
                .setHasCellRequirement(false)
                .setHasMonetaryCost(false)
                .setHasAltitudeSupport(true)
                .setHasSpeedSupport(true)
                .setHasBearingSupport(true)
                .setPowerUsage(if (isGps) ProviderProperties.POWER_USAGE_HIGH else ProviderProperties.POWER_USAGE_LOW)
                .setAccuracy(if (isGps) ProviderProperties.ACCURACY_FINE else ProviderProperties.ACCURACY_COARSE)
                .build()
            locationManager.addTestProvider(name, props)
        } else {
            @Suppress("DEPRECATION")
            locationManager.addTestProvider(
                name,
                /* requiresNetwork = */ !isGps,
                /* requiresSatellite = */ isGps,
                /* requiresCell = */ false,
                /* hasMonetaryCost = */ false,
                /* supportsAltitude = */ true,
                /* supportsSpeed = */ true,
                /* supportsBearing = */ true,
                if (isGps) Criteria.POWER_HIGH else Criteria.POWER_LOW,
                if (isGps) Criteria.ACCURACY_FINE else Criteria.ACCURACY_COARSE,
            )
        }
    }

    /**
     * Publishes one fix on every active provider.
     *
     * The time and elapsed-realtime fields are mandatory: Android rejects a
     * test location without them as "incomplete" (IllegalArgumentException).
     */
    @Synchronized
    fun push(lat: Double, lng: Double, bearing: Double, speed: Double, accuracy: Double, altitude: Double) {
        check(active.isNotEmpty()) { "Mock location was not started" }
        val now = System.currentTimeMillis()
        val elapsed = SystemClock.elapsedRealtimeNanos()
        for (name in active) {
            val location = Location(name).apply {
                latitude = lat
                longitude = lng
                this.altitude = altitude
                this.bearing = bearing.toFloat()
                this.speed = speed.toFloat()
                // Network fixes are naturally less accurate than GPS.
                this.accuracy = (if (name == LocationManager.GPS_PROVIDER) accuracy else accuracy * 3).toFloat()
                time = now
                elapsedRealtimeNanos = elapsed
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    bearingAccuracyDegrees = 10f
                    speedAccuracyMetersPerSecond = 0.5f
                    verticalAccuracyMeters = (accuracy * 1.5).toFloat()
                }
            }
            locationManager.setTestProviderLocation(name, location)
        }
    }

    /**
     * Disables and removes every test provider so the device returns to real
     * locations immediately. Also cleans up providers from a previous process
     * that crashed, so it is safe to call at any time.
     */
    @Synchronized
    fun stop() {
        for (name in PROVIDERS) {
            try {
                locationManager.setTestProviderEnabled(name, false)
            } catch (_: Exception) {
                // Not registered or not allowed: removal below handles the rest.
            }
            try {
                locationManager.removeTestProvider(name)
            } catch (_: Exception) {
                // Already removed.
            }
        }
        active.clear()
    }
}
