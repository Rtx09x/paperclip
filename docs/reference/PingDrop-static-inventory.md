# PingDrop 1.5.3 static inventory

Companion to [the architecture report](PingDrop-research.md). A bundled dependency, declaration, or string establishes presence. Runtime use requires a call site or observation.

## Android application declaration

The manifest launches the PairIP application wrapper, uses AndroidX CoreComponentFactory, declares Android backup and data-extraction rules, permits cleartext traffic, and sets native-library extraction to false. The [decoded manifest evidence](../../.reference/android-package.json) includes the full attributes, element metadata and intent filters.

## Android manifest components

| Type | Name | Exported | Permission | Foreground type | Intent actions |
|---|---|---|---|---|---|
| activity | com.app.pingdrop.MainActivity | True | — | — | android.intent.action.MAIN |
| service | com.app.pingdrop.PingDropListener | True | android.permission.BIND_NOTIFICATION_LISTENER_SERVICE | connectedDevice | android.service.notification.NotificationListenerService |
| activity | com.app.pingdrop.ClipboardPushActivity | False | — | — | — |
| service | com.app.pingdrop.ClipboardTileService | True | android.permission.BIND_QUICK_SETTINGS_TILE | — | android.service.quicksettings.action.QS_TILE |
| service | com.app.pingdrop.link.RingMacTileService | True | android.permission.BIND_QUICK_SETTINGS_TILE | — | android.service.quicksettings.action.QS_TILE |
| receiver | com.app.pingdrop.link.PingDropWidget | True | — | — | android.appwidget.action.APPWIDGET_UPDATE |
| activity | com.app.pingdrop.link.OpenOnMacActivity | True | — | — | android.intent.action.SEND |
| activity | com.app.pingdrop.link.PhotoForMacActivity | False | — | — | — |
| activity | com.app.pingdrop.link.CallPermissionActivity | False | — | — | — |
| activity | com.app.pingdrop.link.CameraForMacActivity | False | — | — | — |
| service | com.app.pingdrop.link.CameraStreamService | False | — | camera | — |
| receiver | com.app.pingdrop.link.PingDropMiniWidget | True | — | — | android.appwidget.action.APPWIDGET_UPDATE |
| activity | com.app.pingdrop.link.WidgetSendFilesActivity | False | — | — | — |
| receiver | com.app.pingdrop.link.StopRingingReceiver | False | — | — | — |
| service | com.app.pingdrop.FileTransferService | False | — | connectedDevice | — |
| activity | com.app.pingdrop.ShareActivity | True | — | — | android.intent.action.SEND, android.intent.action.SEND_MULTIPLE |
| provider | androidx.core.content.FileProvider | False | — | — | — |
| service | androidx.camera.core.impl.MetadataHolderService | False | — | — | — |
| service | com.google.mlkit.common.internal.MlKitComponentDiscoveryService | False | — | — | — |
| provider | com.google.mlkit.common.internal.MlKitInitProvider | False | — | — | — |
| activity | com.android.billingclient.api.ProxyBillingActivity | False | — | — | — |
| activity | com.android.billingclient.api.ProxyBillingActivityV2 | False | — | — | — |
| activity | com.google.android.gms.common.api.GoogleApiActivity | False | — | — | — |
| activity | com.google.android.gms.ads.AdActivity | False | — | — | — |
| provider | com.google.android.gms.ads.MobileAdsInitProvider | False | — | — | — |
| service | com.google.android.gms.ads.AdService | False | — | — | — |
| activity | com.google.android.gms.ads.OutOfContextTestingActivity | False | — | — | — |
| activity | com.google.android.gms.ads.NotificationHandlerActivity | False | — | — | — |
| provider | androidx.startup.InitializationProvider | False | — | — | — |
| service | androidx.work.impl.background.systemalarm.SystemAlarmService | False | — | — | — |
| service | androidx.work.impl.background.systemjob.SystemJobService | True | android.permission.BIND_JOB_SERVICE | — | — |
| service | androidx.work.impl.foreground.SystemForegroundService | False | — | — | — |
| receiver | androidx.work.impl.utils.ForceStopRunnable$BroadcastReceiver | False | — | — | — |
| receiver | androidx.work.impl.background.systemalarm.ConstraintProxy$BatteryChargingProxy | False | — | — | android.intent.action.ACTION_POWER_CONNECTED, android.intent.action.ACTION_POWER_DISCONNECTED |
| receiver | androidx.work.impl.background.systemalarm.ConstraintProxy$BatteryNotLowProxy | False | — | — | android.intent.action.BATTERY_OKAY, android.intent.action.BATTERY_LOW |
| receiver | androidx.work.impl.background.systemalarm.ConstraintProxy$StorageNotLowProxy | False | — | — | android.intent.action.DEVICE_STORAGE_LOW, android.intent.action.DEVICE_STORAGE_OK |
| receiver | androidx.work.impl.background.systemalarm.ConstraintProxy$NetworkStateProxy | False | — | — | android.net.conn.CONNECTIVITY_CHANGE |
| receiver | androidx.work.impl.background.systemalarm.RescheduleReceiver | False | — | — | android.intent.action.BOOT_COMPLETED, android.intent.action.TIME_SET, android.intent.action.TIMEZONE_CHANGED |
| receiver | androidx.work.impl.background.systemalarm.ConstraintProxyUpdateReceiver | False | — | — | androidx.work.impl.background.systemalarm.UpdateProxies |
| receiver | androidx.work.impl.diagnostics.DiagnosticsReceiver | True | android.permission.DUMP | — | androidx.work.diagnostics.REQUEST_DIAGNOSTICS |
| receiver | androidx.profileinstaller.ProfileInstallReceiver | True | android.permission.DUMP | — | androidx.profileinstaller.action.INSTALL_PROFILE, androidx.profileinstaller.action.SKIP_FILE, androidx.profileinstaller.action.SAVE_PROFILE, androidx.profileinstaller.action.BENCHMARK_OPERATION |
| service | com.google.android.datatransport.runtime.backends.TransportBackendDiscovery | False | — | — | — |
| service | com.google.android.datatransport.runtime.scheduling.jobscheduling.JobInfoSchedulerService | False | android.permission.BIND_JOB_SERVICE | — | — |
| receiver | com.google.android.datatransport.runtime.scheduling.jobscheduling.AlarmManagerSchedulerBroadcastReceiver | False | — | — | — |
| service | androidx.room.MultiInstanceInvalidationService | False | — | — | — |
| activity | com.google.android.play.core.common.PlayCoreDialogWrapperActivity | False | — | — | — |
| activity | com.pairip.licensecheck.LicenseActivity | False | — | — | — |

## Android manifest permissions

- `android.permission.INTERNET`
- `android.permission.ACCESS_NETWORK_STATE`
- `android.permission.CAMERA`
- `android.permission.BLUETOOTH`
- `android.permission.BLUETOOTH_ADMIN`
- `android.permission.ACCESS_COARSE_LOCATION`
- `android.permission.ACCESS_FINE_LOCATION`
- `android.permission.BLUETOOTH_SCAN`
- `android.permission.BLUETOOTH_CONNECT`
- `android.permission.BLUETOOTH_ADVERTISE`
- `android.permission.FOREGROUND_SERVICE`
- `android.permission.FOREGROUND_SERVICE_CONNECTED_DEVICE`
- `android.permission.FOREGROUND_SERVICE_CAMERA`
- `com.android.vending.BILLING`
- `android.permission.VIBRATE`
- `android.permission.ANSWER_PHONE_CALLS`
- `android.permission.MODIFY_AUDIO_SETTINGS`
- `android.permission.SYSTEM_ALERT_WINDOW`
- `com.google.android.gms.permission.AD_ID`
- `android.permission.POST_NOTIFICATIONS`
- `android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`
- `android.permission.WRITE_EXTERNAL_STORAGE`
- `android.permission.CHANGE_WIFI_MULTICAST_STATE`
- `android.permission.ACCESS_WIFI_STATE`
- `android.permission.ACCESS_ADSERVICES_AD_ID`
- `android.permission.ACCESS_ADSERVICES_ATTRIBUTION`
- `android.permission.ACCESS_ADSERVICES_TOPICS`
- `android.permission.WAKE_LOCK`
- `com.app.pingdrop.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`
- `com.android.vending.CHECK_LICENSE`

## Android packaged dependency versions

| Marker | Version |
|---|---|
| androidx.activity_activity-compose | 1.8.2 |
| androidx.activity_activity-ktx | 1.8.2 |
| androidx.activity_activity | 1.8.2 |
| androidx.annotation_annotation-experimental | 1.4.1 |
| androidx.appcompat_appcompat-resources | 1.6.1 |
| androidx.appcompat_appcompat | 1.6.1 |
| androidx.arch.core_core-runtime | task ':arch:core:core-runtime:writeVersionFile' property 'version' |
| androidx.autofill_autofill | 1.0.0 |
| androidx.browser_browser | 1.8.0 |
| androidx.camera_camera-camera2 | 1.4.2 |
| androidx.camera_camera-core | 1.4.2 |
| androidx.camera_camera-lifecycle | 1.4.2 |
| androidx.camera_camera-video | 1.4.2 |
| androidx.camera_camera-view | 1.4.2 |
| androidx.compose.animation_animation-core | 1.7.0 |
| androidx.compose.animation_animation | 1.7.0 |
| androidx.compose.foundation_foundation-layout | 1.7.0 |
| androidx.compose.foundation_foundation | 1.7.0 |
| androidx.compose.material3_material3 | 1.3.0 |
| androidx.compose.material_material-icons-core | 1.7.0 |
| androidx.compose.material_material-icons-extended | 1.7.0 |
| androidx.compose.material_material-ripple | 1.7.0 |
| androidx.compose.runtime_runtime-saveable | 1.7.0 |
| androidx.compose.runtime_runtime | 1.7.0 |
| androidx.compose.ui_ui-geometry | 1.7.0 |
| androidx.compose.ui_ui-graphics | 1.7.0 |
| androidx.compose.ui_ui-text | 1.7.0 |
| androidx.compose.ui_ui-tooling-preview | 1.7.0 |
| androidx.compose.ui_ui-unit | 1.7.0 |
| androidx.compose.ui_ui-util | 1.7.0 |
| androidx.compose.ui_ui | 1.7.0 |
| androidx.core_core-ktx | 1.15.0 |
| androidx.core_core | 1.15.0 |
| androidx.cursoradapter_cursoradapter | 1.0.0 |
| androidx.customview_customview-poolingcontainer | 1.0.0 |
| androidx.customview_customview | 1.0.0 |
| androidx.datastore_datastore-core | 1.1.1 |
| androidx.datastore_datastore-preferences | 1.1.1 |
| androidx.datastore_datastore | 1.1.1 |
| androidx.drawerlayout_drawerlayout | 1.0.0 |
| androidx.emoji2_emoji2-views-helper | 1.3.0 |
| androidx.emoji2_emoji2 | 1.3.0 |
| androidx.exifinterface_exifinterface | 1.3.2 |
| androidx.fragment_fragment-ktx | 1.8.9 |
| androidx.fragment_fragment | 1.8.9 |
| androidx.graphics_graphics-path | 1.0.1 |
| androidx.interpolator_interpolator | 1.0.0 |
| androidx.lifecycle_lifecycle-livedata-core-ktx | 2.8.3 |
| androidx.lifecycle_lifecycle-livedata-core | 2.8.3 |
| androidx.lifecycle_lifecycle-livedata | 2.8.3 |
| androidx.lifecycle_lifecycle-process | 2.8.3 |
| androidx.lifecycle_lifecycle-runtime-compose | 2.8.3 |
| androidx.lifecycle_lifecycle-runtime-ktx | 2.8.3 |
| androidx.lifecycle_lifecycle-runtime | 2.8.3 |
| androidx.lifecycle_lifecycle-service | 2.8.3 |
| androidx.lifecycle_lifecycle-viewmodel-compose | 2.8.3 |
| androidx.lifecycle_lifecycle-viewmodel-ktx | 2.8.3 |
| androidx.lifecycle_lifecycle-viewmodel-savedstate | 2.8.3 |
| androidx.lifecycle_lifecycle-viewmodel | 2.8.3 |
| androidx.loader_loader | 1.0.0 |
| androidx.privacysandbox.ads_ads-adservices-java | 1.0.0-beta05 |
| androidx.privacysandbox.ads_ads-adservices | 1.0.0-beta05 |
| androidx.profileinstaller_profileinstaller | 1.3.1 |
| androidx.room_room-runtime | 2.2.5 |
| androidx.savedstate_savedstate-ktx | 1.2.1 |
| androidx.savedstate_savedstate | 1.2.1 |
| androidx.sqlite_sqlite-framework | 2.1.0 |
| androidx.sqlite_sqlite | 2.1.0 |
| androidx.startup_startup-runtime | 1.1.1 |
| androidx.tracing_tracing-ktx | 1.2.0 |
| androidx.tracing_tracing | 1.2.0 |
| androidx.vectordrawable_vectordrawable-animated | 1.1.0 |
| androidx.vectordrawable_vectordrawable | 1.1.0 |
| androidx.versionedparcelable_versionedparcelable | 1.1.1 |
| androidx.viewpager_viewpager | 1.0.0 |
| androidx.webkit_webkit | 1.11.0-alpha02 |
| androidx.work_work-runtime | 2.7.0 |
| kotlinx_coroutines_android | 1.7.3 |
| kotlinx_coroutines_core | 1.7.3 |

## Android app-defined actions and preference namespaces

The string index below searches all decompiled Java files for package-scoped action constants, and app-source areas for named SharedPreferences calls.

### App-scoped actions

| Name | Referencing files |
|---|---|
| `com.app.pingdrop.ACTION_CLIPBOARD_SYNC_CHANGED` | com/app/pingdrop/PingDropListener.java, t6/q4.java, t6/z4.java |
| `com.app.pingdrop.ACTION_DISCONNECT` | com/app/pingdrop/PingDropListener.java, t6/s0.java, t6/z4.java |
| `com.app.pingdrop.ACTION_FILE_ACCEPT` | com/app/pingdrop/PingDropListener.java, t6/z4.java |
| `com.app.pingdrop.ACTION_FILE_CANCEL` | com/app/pingdrop/FileTransferService.java, com/app/pingdrop/PingDropListener.java, t6/w1.java |
| `com.app.pingdrop.ACTION_FILE_CANCEL_TO_MAC` | com/app/pingdrop/FileTransferService.java, com/app/pingdrop/PingDropListener.java, t6/z4.java |
| `com.app.pingdrop.ACTION_FILE_DECLINE` | com/app/pingdrop/PingDropListener.java, t6/z4.java |
| `com.app.pingdrop.ACTION_FILE_RECEIVE` | com/app/pingdrop/FileTransferService.java, com/app/pingdrop/PingDropListener.java, t6/z4.java |
| `com.app.pingdrop.ACTION_FILE_RECEIVER_FAILED` | com/app/pingdrop/PingDropListener.java, t6/z4.java |
| `com.app.pingdrop.ACTION_FILE_RECEIVER_READY` | com/app/pingdrop/PingDropListener.java, t6/z4.java |
| `com.app.pingdrop.ACTION_FILE_SEND` | com/app/pingdrop/FileTransferService.java, com/app/pingdrop/PingDropListener.java |
| `com.app.pingdrop.ACTION_FILE_TRANSFER_DONE` | com/app/pingdrop/FileTransferService.java, com/app/pingdrop/PingDropListener.java, t6/z4.java |
| `com.app.pingdrop.ACTION_PUSH_CLIPBOARD` | com/app/pingdrop/PingDropListener.java, com/app/pingdrop/ShareActivity.java, t6/p0.java, t6/z4.java |
| `com.app.pingdrop.ACTION_PUSH_CLIPBOARD_IMAGE` | com/app/pingdrop/PingDropListener.java, t6/p0.java, t6/z4.java |
| `com.app.pingdrop.ACTION_RECONNECT` | com/app/pingdrop/PingDropListener.java, t6/w1.java, t6/z4.java, w6/c0.java |
| `com.app.pingdrop.ACTION_RECOPY_CLIPBOARD` | com/app/pingdrop/PingDropListener.java, t6/s1.java, t6/z4.java |
| `com.app.pingdrop.ACTION_RESTART_DISCOVERY` | com/app/pingdrop/PingDropListener.java, t6/s0.java, t6/z4.java |
| `com.app.pingdrop.ACTION_SEND_FILES_TO_MAC` | com/app/pingdrop/PingDropListener.java, com/app/pingdrop/ShareActivity.java, com/app/pingdrop/link/PhotoForMacActivity.java, com/app/pingdrop/link/WidgetSendFilesActivity.java, t6/s1.java, t6/z4.java, w6/z.java |
| `com.app.pingdrop.ACTION_SEND_HEARTBEAT` | com/app/pingdrop/FileTransferService.java, com/app/pingdrop/PingDropListener.java, t6/z4.java |
| `com.app.pingdrop.ACTION_STOP_RINGING` | com/app/pingdrop/link/StopRingingReceiver.java, r5/f.java |
| `com.app.pingdrop.camera.DECLINE` | com/app/pingdrop/link/CameraStreamService.java, w6/c0.java |
| `com.app.pingdrop.camera.QUALITY` | com/app/pingdrop/link/CameraStreamService.java, w6/w.java |
| `com.app.pingdrop.camera.QUALITY_NEXT` | com/app/pingdrop/link/CameraStreamService.java |
| `com.app.pingdrop.camera.START` | com/app/pingdrop/link/CameraStreamService.java, w6/w.java |
| `com.app.pingdrop.camera.STOP` | com/app/pingdrop/link/CameraForMacActivity.java, com/app/pingdrop/link/CameraStreamService.java, t6/w1.java |
| `com.app.pingdrop.camera.SWITCH` | com/app/pingdrop/link/CameraStreamService.java, w6/w.java |

### Preference namespaces

| Name | Referencing files |
|---|---|
| `pingdrop_app_prefs` | com/app/pingdrop/FileTransferService.java, com/app/pingdrop/PingDropListener.java, com/app/pingdrop/ShareActivity.java, com/app/pingdrop/link/PhotoForMacActivity.java, com/app/pingdrop/link/RingMacTileService.java, com/app/pingdrop/link/WidgetSendFilesActivity.java, t6/f5.java, t6/j5.java, t6/k4.java, t6/l5.java, t6/m.java, t6/n4.java, t6/o4.java, t6/p0.java, t6/q4.java, t6/s0.java, t6/s4.java, t6/v.java, t6/w1.java, t6/z4.java, w6/c0.java, w6/d0.java, w6/g0.java, w6/z.java |
| `pingdrop_bt_reason` | com/app/pingdrop/PingDropListener.java, t6/k.java |
| `pingdrop_calls` | com/app/pingdrop/PingDropListener.java |
| `pingdrop_camera` | w6/w.java |
| `pingdrop_find_phone` | w6/k0.java |
| `pingdrop_folder_auto_send` | t6/m1.java, t6/q5.java, w6/z.java |
| `pingdrop_mac_ports` | com/app/pingdrop/PingDropListener.java, t6/l5.java, w6/c0.java, w6/j0.java, w6/l.java, w6/w.java |
| `pingdrop_media_link` | w6/g0.java |
| `pingdrop_our_mac` | t6/b5.java, t6/f5.java, t6/s4.java |
| `pingdrop_phone_ports` | w6/j0.java |
| `pingdrop_pro_prefs` | com/app/pingdrop/PingDropListener.java, t6/p0.java, t6/s0.java |
| `pingdrop_proximity` | com/app/pingdrop/PingDropListener.java |
| `pingdrop_setup_guide` | t6/y3.java |
| `pingdrop_theme_prefs` | t6/n4.java |
| `pingdrop_tips` | com/app/pingdrop/MainActivity.java, t6/s1.java, w6/o0.java |
| `pingdrop_transfer` | com/app/pingdrop/PingDropListener.java, com/app/pingdrop/link/CameraStreamService.java, w6/l.java |
| `pingdrop_transfer_limit` | com/app/pingdrop/PingDropApplication.java |
| `pingdrop_usage_meter` | w6/q0.java |
| `review_prompt` | com/app/pingdrop/PingDropApplication.java |

## Mac executable and extension targets

| Bundle | ID | Extension point |
|---|---|---|
| Contents/Info.plist | `com.app.PingDrop` | — |
| Contents/Library/SystemExtensions/com.app.PingDrop.Camera.systemextension/Contents/Info.plist | `com.app.PingDrop.Camera` | — |
| Contents/PlugIns/PingDropShare.appex/Contents/Info.plist | `com.app.PingDrop.Share` | com.apple.share-services |
| Contents/PlugIns/PingDropWidget.appex/Contents/Info.plist | `com.app.PingDrop.Widget` | com.apple.widgetkit-extension |

## Mac linked frameworks

- `Sparkle`
- `Foundation`
- `AVFoundation`
- `AppIntents`
- `AppKit`
- `Combine`
- `CoreBluetooth`
- `CoreFoundation`
- `CoreGraphics`
- `CoreImage`
- `CoreMedia`
- `CoreMediaIO`
- `CoreText`
- `CoreVideo`
- `CryptoKit`
- `EventKit`
- `IOKit`
- `MetricKit`
- `Network`
- `QuartzCore`
- `ServiceManagement`
- `SwiftUI`
- `Symbols`
- `SystemExtensions`
- `UserNotifications`
- `VideoToolbox`
- `WidgetKit`

## Mac main app entitlements

| Key | Value |
|---|---|
| `com.apple.application-identifier` | `"CFQ53B2735.com.app.PingDrop"` |
| `com.apple.developer.system-extension.install` | `true` |
| `com.apple.developer.team-identifier` | `"CFQ53B2735"` |
| `com.apple.security.app-sandbox` | `true` |
| `com.apple.security.application-groups` | `["CFQ53B2735.com.app.PingDrop"]` |
| `com.apple.security.device.bluetooth` | `true` |
| `com.apple.security.device.camera` | `true` |
| `com.apple.security.files.bookmarks.app-scope` | `true` |
| `com.apple.security.files.downloads.read-write` | `true` |
| `com.apple.security.files.user-selected.read-write` | `true` |
| `com.apple.security.network.client` | `true` |
| `com.apple.security.network.server` | `true` |
| `com.apple.security.personal-information.calendars` | `true` |
| `com.apple.security.temporary-exception.mach-lookup.global-name` | `["com.app.PingDrop-spks", "com.app.PingDrop-spki"]` |

## Mac recovered Swift types

This is the nominal-type inventory from all four REA dispatch reports. Compiler-generated support types can appear in the results.

### mac-PingDropShare-dispatch

| Kind | Type | Module |
|---|---|---|
| class | `ShareViewController` | PingDropShare |

### mac-PingDropWidget-dispatch

| Kind | Type | Module |
|---|---|---|
| struct | `PingDropWidgetBundle` | PingDropWidget |
| struct | `PhoneWidget` | PingDropWidget |
| struct | `PhoneEntry` | PingDropWidget |
| struct | `PhoneProvider` | PingDropWidget |
| struct | `PhoneWidgetView` | PingDropWidget |

### mac-com.app.PingDrop.Camera-dispatch

| Kind | Type | Module |
|---|---|---|
| class | `CVPixelBufferPool` | __C |
| class | `CVBuffer` | __C |
| struct | `CMIOExtensionProperty` | __C |
| class | `CGColor` | __C |
| class | `CTFont` | __C |
| struct | `Key` | __C |
| class | `CFString` | __C |
| class | `CMSampleBuffer` | __C |
| class | `CameraProviderSource` | com_app_PingDrop_Camera |
| class | `CameraDeviceSource` | com_app_PingDrop_Camera |
| class | `CameraStreamSource` | com_app_PingDrop_Camera |

### mac-dispatch

| Kind | Type | Module |
|---|---|---|
| class | `AppUpdater` | PingDrop |
| class | `CVPixelBufferPool` | __C |
| class | `VTDecompressionSession` | __C |
| class | `CMSimpleQueue` | __C |
| class | `CMFormatDescription` | __C |
| class | `CFRunLoopSource` | __C |
| class | `CGColor` | __C |
| struct | `PropertyKey` | __C |
| struct | `ReadingOptionKey` | __C |
| struct | `PasteboardType` | __C |
| class | `CFString` | __C |
| struct | `CIContextOption` | __C |
| class | `CMSampleBuffer` | __C |
| struct | `URLResourceKey` | __C |
| struct | `FileAttributeKey` | __C |
| struct | `UpdateAvailableRow` | PingDrop |
| struct | `UpdatesSettingsSection` | PingDrop |
| struct | `Name` | __C |
| class | `AutoLock` | PingDrop |
| enum | `AutoLock.Reach` | PingDrop |
| struct | `AutoLockSettingsSection` | PingDrop |
| struct | `BatteryAlertRules` | PingDrop |
| struct | `BatteryAlert` | PingDrop |
| class | `BatteryAlerts` | PingDrop |
| struct | `BatteryAlertsEditor` | PingDrop |
| struct | `AlertRow` | PingDrop |
| class | `BluetoothOnlyReason` | PingDrop |
| struct | `BluetoothOnlyInfoButton` | PingDrop |
| enum | `CalendarReminderRules` | PingDrop |
| struct | `CalendarReminderRules.Event` | PingDrop |
| class | `CalendarReminders` | PingDrop |
| enum | `CalendarReminders.Access` | PingDrop |
| enum | `ChunkPipe.Item` | PingDrop |
| class | `ClipboardHistoryStore` | PingDrop |
| struct | `ClipboardRecord` | PingDrop |
| enum | `ClipboardRecord.CodingKeys` | PingDrop |
| enum | `ClipboardOrigin` | PingDrop |
| class | `ClipboardHistoryWindowController` | PingDrop |
| struct | `ClipboardHistoryWindowView` | PingDrop |
| struct | `ClipboardHistoryRowView` | PingDrop |
| class | `ClipboardToastController` | PingDrop |
| struct | `ClipboardToastView` | PingDrop |
| class | `CrashReports` | PingDrop |
| class | `FileTransferManager` | PingDrop |
| struct | `FileTransferManager.PendingSend` | PingDrop |
| struct | `IncomingFileOffer` | PingDrop |
| struct | `FileTransferProgress` | PingDrop |
| struct | `IncomingFileOffer.FileInfo` | PingDrop |
| class | `FileTransferProgressWindowController` | PingDrop |
| class | `FileTransferIncomingWindowController` | PingDrop |
| struct | `IncomingFileOfferView` | PingDrop |
| struct | `FileTransferProgressView` | PingDrop |
| class | `GlassWindowProbe.Probe` | PingDrop |
| struct | `WindowGlass` | PingDrop |
| struct | `GlassWindowProbe` | PingDrop |
| struct | `HUDSurface` | PingDrop |
| struct | `ClassicBackground` | PingDrop |
| struct | `OptionalGlass` | PingDrop |
| struct | `GlassMenuPanel` | PingDrop |
| struct | `MenuSheet` | PingDrop |
| struct | `MenuRow` | PingDrop |
| struct | `MenuSectionHeader` | PingDrop |
| struct | `MenuSeparator` | PingDrop |
| struct | `QuickAction` | PingDrop |
| struct | `MenuDeviceHeader` | PingDrop |
| struct | `ConnectionChip` | PingDrop |
| struct | `BatteryRing` | PingDrop |
| struct | `GlassStatusPanel` | PingDrop |
| struct | `GlassCircle` | PingDrop |
| struct | `GlassListModule` | PingDrop |
| struct | `GlassTile` | PingDrop |
| struct | `GlassNotice` | PingDrop |
| struct | `GlassPhoneModule` | PingDrop |
| struct | `ProBadge` | PingDrop |
| struct | `KeepRunningNotice` | PingDrop |
| struct | `LoginItemNotice` | PingDrop |
| class | `PhoneRing` | PingDrop |
| class | `MacRinger` | PingDrop |
| class | `RingSound` | PingDrop |
| class | `NowPlaying` | PingDrop |
| struct | `MacRingingView` | PingDrop |
| struct | `RingSoundSettingsSection` | PingDrop |
| class | `AppearanceSettings` | PingDrop |
| class | `HostWindowBackdrop.BackdropProbe` | PingDrop |
| struct | `PanelBackground` | PingDrop |
| struct | `AppearanceSettingsRows` | PingDrop |
| struct | `PDInsideGlassKey` | PingDrop |
| struct | `HostWindowBackdrop` | PingDrop |
| struct | `TileBackground` | PingDrop |
| struct | `ClearPanelBackground` | PingDrop |
| struct | `PDSurface` | PingDrop |
| struct | `PDGlassGroup` | PingDrop |
| class | `LocalNetworkCheck` | PingDrop |
| struct | `LocalNetworkNotice` | PingDrop |
| class | `MacReconnect` | PingDrop |
| struct | `ReconnectRow` | PingDrop |
| class | `MenuBarDropTargetController` | PingDrop |
| class | `DropPillWindow` | PingDrop |
| class | `DropPillView` | PingDrop |
| class | `NotificationHistoryStore` | PingDrop |
| class | `NotificationHistoryWindowController` | PingDrop |
| struct | `NotificationRecord` | PingDrop |
| enum | `NotificationRecord.CodingKeys` | PingDrop |
| struct | `NotificationHistoryView` | PingDrop |
| struct | `NotificationHistoryRow` | PingDrop |
| class | `NotificationServer` | PingDrop |
| struct | `NotificationServer.NotificationPayload` | PingDrop |
| enum | `NotificationServer.NotificationPayload.CodingKeys` | PingDrop |
| struct | `NotificationServer.LocalIPv4` | PingDrop |
| struct | `NowPlayingCard` | PingDrop |
| struct | `MediaButton` | PingDrop |
| class | `PairingProgress` | PingDrop |
| class | `PairingQRCodeWindowController` | PingDrop |
| enum | `PairingProgress.Stage` | PingDrop |
| struct | `PairingQRCodeView` | PingDrop |
| struct | `PhoneActionsRow` | PingDrop |
| struct | `PhoneActionButton` | PingDrop |
| class | `PhoneCall` | PingDrop |
| class | `CallCardPanel` | PingDrop |
| class | `FirstClickHostingView` | PingDrop |
| enum | `PhoneCall.State` | PingDrop |
| struct | `PhoneCallCard` | PingDrop |
| struct | `OngoingCallRow` | PingDrop |
| class | `PhoneCamera` | PingDrop |
| class | `CameraLayerView` | PingDrop |
| enum | `PhoneCamera.Phase` | PingDrop |
| struct | `PhoneCameraView` | PingDrop |
| struct | `CameraLayerRepresentable` | PingDrop |
| class | `PingDiagnostics` | PingDrop |
| struct | `DiagnosticsSettingsSection` | PingDrop |
| struct | `PingDropApp` | PingDrop |
| struct | `StatusPanelView` | PingDrop |
| struct | `MenuBarStatusLabel` | PingDrop |
| struct | `ActionRow` | PingDrop |
| struct | `UpdateNoticeRow` | PingDrop |
| struct | `LiveBadge` | PingDrop |
| class | `ProFileSettings` | PingDrop |
| enum | `ProFileSettings.Location` | PingDrop |
| class | `PromoCodeEntry` | PingDrop |
| struct | `PromoCodeRow` | PingDrop |
| struct | `ProSettingsSection` | PingDrop |
| class | `ProStatus` | PingDrop |
| class | `ReplayGuard` | PingDrop |
| enum | `ReplayGuard.Verdict` | PingDrop |
| class | `SendToPhoneService` | PingDrop |
| struct | `SettingsView` | PingDrop |
| struct | `SupportLink` | PingDrop |
| struct | `SettingsPane` | PingDrop |
| struct | `SupportLinkStyle` | PingDrop |
| class | `SiriShortcutsStatus` | PingDrop |
| struct | `SiriShortcutsSettingsSection` | PingDrop |
| class | `TransferHistoryStore` | PingDrop |
| struct | `TransferRecord` | PingDrop |
| enum | `TransferRecord.CodingKeys` | PingDrop |
| enum | `TransferStatus` | PingDrop |
| enum | `TransferDirection` | PingDrop |
| class | `TransferHistoryWindowController` | PingDrop |
| struct | `TransferHistoryWindowView` | PingDrop |
| struct | `TransferHistoryRowView` | PingDrop |
| class | `VirtualCamera` | PingDrop |
| class | `SinkFeeder` | PingDrop |
| enum | `VirtualCamera.Install` | PingDrop |
| struct | `VirtualCameraSettingsSection` | PingDrop |
| class | `WidgetBridge` | PingDrop |
| class | `PingDropURLHandler` | PingDrop |
| struct | `PingDropShortcuts` | PingDrop |
| struct | `StopRingingIntent` | PingDrop |
| struct | `OpenLinkOnPhoneIntent` | PingDrop |
| struct | `SendFilesToPhoneIntent` | PingDrop |
| struct | `PhoneBatteryIntent` | PingDrop |
| struct | `RingPhoneIntent` | PingDrop |
| class | `ResourceBundleClass` | PingDrop |

