import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let permissionRegistrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "NotificationPermissionBridge"
    ) {
      NotificationPermissionBridge.register(with: permissionRegistrar)
    }
    guard let appleRegistrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "AppleAuthorizationBridge"
    ) else {
      return
    }
    AppleAuthorizationBridge.register(with: appleRegistrar)
  }
}

/// Reads notification permission without prompting and opens this app's
/// Settings page.  Kept here so no Xcode project file changes are needed.
final class NotificationPermissionBridge: NSObject, FlutterPlugin {
  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "tw.org.ntubtob.portal/notification-permission",
      binaryMessenger: registrar.messenger()
    )
    registrar.addMethodCallDelegate(NotificationPermissionBridge(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "status":
      UNUserNotificationCenter.current().getNotificationSettings { settings in
        let status: String
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
          status = "granted"
        case .denied:
          status = "denied"
        case .notDetermined:
          status = "not_determined"
        @unknown default:
          status = "not_determined"
        }
        DispatchQueue.main.async { result(status) }
      }
    case "openSettings":
      guard let url = URL(string: UIApplication.openSettingsURLString) else {
        result(nil)
        return
      }
      UIApplication.shared.open(url) { _ in result(nil) }
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
