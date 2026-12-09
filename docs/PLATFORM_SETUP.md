# Platform setup

## Android

### 1. Developer Options

1. Open **Settings → About phone**. On Samsung, go to *About phone → Software information*. On Xiaomi, go to *About phone → MIUI/HyperOS version*.
2. Tap **Build number** seven times and enter your PIN if asked.
3. **Developer options** now appears under *Settings → System*. On some phones it is at the bottom of Settings instead.

### 2. Select the mock location app

*Developer options → Select mock location app → Mock Location Simulator*.

Android stores this choice as the `android:mock_location` app-op. The app reads it with `AppOpsManager.unsafeCheckOpNoThrow` (API 29+) to show its status in the Setup guide. If the app isn't selected, every `LocationManager` test-provider call throws `SecurityException`. The Kotlin channel converts that into a `NOT_MOCK_APP` error, which the UI shows with a **Fix** button.

The app appears in that list only because the manifest declares:

```xml
<uses-permission android:name="android.permission.ACCESS_MOCK_LOCATION"
    tools:ignore="MockLocation,ProtectedPermissions" />
```

This is not a runtime permission. The user grants it by selecting the app.

### 3. Runtime permissions

| Permission | Why | Requested |
|---|---|---|
| `ACCESS_FINE_LOCATION` / `ACCESS_COARSE_LOCATION` | Show your position. Also required on Android 14+ before starting a `location`-type foreground service. | Setup guide step 1, or the first tap on "my location" |
| `POST_NOTIFICATIONS` (Android 13+) | Show the simulation notification and its buttons | Setup guide step 2 |

`ACCESS_BACKGROUND_LOCATION` is **not** requested. The foreground service is always started while the app is visible, and Android counts that as foreground location access. Add the permission only if you change the code to start the service from the background.

### 4. Manifest entries

`android/app/src/main/AndroidManifest.xml` contains:

```xml
<uses-permission android:name="android.permission.INTERNET" />
<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" />
<uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION" />
<uses-permission android:name="android.permission.ACCESS_MOCK_LOCATION" tools:ignore="MockLocation,ProtectedPermissions" />
<uses-permission android:name="android.permission.FOREGROUND_SERVICE" />
<uses-permission android:name="android.permission.FOREGROUND_SERVICE_LOCATION" />
<uses-permission android:name="android.permission.WAKE_LOCK" />
<uses-permission android:name="android.permission.POST_NOTIFICATIONS" />

<application android:name=".MockLocationApplication" ...>
  <service
      android:name=".SimulationForegroundService"
      android:exported="false"
      android:foregroundServiceType="location" />
</application>
```

### Android version differences

| Version | What changes | How the app handles it |
|---|---|---|
| 7–8 (API 24–26) | `addTestProvider` takes ten positional arguments. | `MockLocationController` uses the deprecated overload below API 31. |
| 8.0 (API 26) | Notification channels are required. Background service limits apply. | `SimulationNotifications` creates a low-importance channel. The service starts with `startForegroundService` while the app is visible. |
| 8.0+ | A `Location` without `elapsedRealtimeNanos` is rejected as incomplete. | Time, elapsed time and accuracy fields are always set. Bearing, speed and vertical accuracy are set on API 26+. |
| 10 (API 29) | `startForeground` takes a service type. | `ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION` is passed through `ServiceCompat`. |
| 12 (API 31) | `ProviderProperties` replaces the boolean overload of `addTestProvider`. Apps can't start foreground services from the background. | The builder is used on API 31+. The service starts only from UI actions. |
| 13 (API 33) | `POST_NOTIFICATIONS` is a runtime permission. | Requested in the Setup guide. Notification updates are skipped silently when it's denied. |
| 14 (API 34) | `FOREGROUND_SERVICE_LOCATION` is required, and so is a granted location permission when the service starts. | Declared in the manifest. Location is requested in the Setup guide. |
| 12+ (Pixel), all OEM skins | Aggressive battery management. | A partial wake lock plus the foreground service. The guide links to app battery settings ("Unrestricted"). |

### Known Android restrictions and why they exist

- **Only one mock location app at a time, chosen by the user.** This stops arbitrary apps from silently faking your location.
- **`Location.isMock()` (`isFromMockProvider()` before API 31) is set by the system on every mocked fix.** Apps can detect, and are allowed to reject, mock locations. Banking, ride-hailing and game apps often do. This is intended, and this tool does not try to hide it.
- **Developer Options must stay on.** Turning them off disables mock locations immediately.
- **OEM task killers** (Xiaomi, Huawei, Samsung, OnePlus and others) may kill even foreground services. If that happens, the app offers to restore the simulation the next time it opens.

## iOS

iOS has no public API for changing the system-wide location, and App Store apps aren't allowed to do it. On iOS, the app supports building, saving and previewing routes, running the simulation inside the app only, and exporting routes as **GPX for Xcode**.

### GPX export workflow

1. Build or load a route, then save it.
2. Open **Saved routes**, tap **⋮ → Export GPX for Xcode** on the route, and send the file to your Mac (AirDrop, Files, email).

This export differs from the standard **Export GPX**. Xcode plays `<wpt>` elements in order and uses their `<time>` values to set the speed. So the export resamples the road-following path every 10 m and stamps each point using the vehicle's average speed. A waypoint pause appears as a repeated point with a later time.

### Playing a GPX file in Xcode (Simulated Location)

1. Open the Xcode project of the **app you want to test**, not this one.
2. Drag the `.gpx` file into the project navigator. Leave it out of any target unless you want it bundled.
3. Run the app on a simulator or a connected device.
4. In the debug bar, click the **location arrow** (Simulate Location) and pick your GPX file. You can also use **Debug → Simulate Location → <file>**.
5. To play it automatically on every launch, open **Product → Scheme → Edit Scheme… → Run → Options**, select **Allow Location Simulation**, and choose the file as the **Default Location**.

To stop, choose **Don't Simulate Location** from the same menu.

On the iOS Simulator without Xcode, *Features → Location → Custom Location…* accepts a single point. GPX playback needs Xcode.

### Known iOS restrictions and why they exist

- **No system-wide spoofing for third-party apps.** This is a platform security and privacy rule. Location injection is available only to developer tools (Xcode, `simctl`) attached to a device or simulator under development.
- **Background execution is limited.** iOS has no equivalent of an Android foreground service for arbitrary work. The in-app preview pauses when the app goes to the background.
