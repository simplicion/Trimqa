import Flutter
import UIKit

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
    MediaEnginePlugin.register(with: engineBridge.pluginRegistry.registrar(forPlugin: "MediaEnginePlugin"))
    if let shareRegistrar = engineBridge.pluginRegistry.registrar(forPlugin: "ShareIntakeChannel") {
      let shareChannel = FlutterMethodChannel(
        name: "com.workspace180.socialmanager/share_intake",
        binaryMessenger: shareRegistrar.messenger()
      )
      shareChannel.setMethodCallHandler { call, result in
        if call.method == "getInitialShare" {
          let defaults = UserDefaults(suiteName: "group.com.workspace180.social")
          if let payload = defaults?.dictionary(forKey: "pending_share_payload") {
            defaults?.removeObject(forKey: "pending_share_payload")
            defaults?.synchronize()
            result(payload)
          } else {
            result(nil)
          }
        } else {
          result(FlutterMethodNotImplemented)
        }
      }
    }
    if let devRegistrar = engineBridge.pluginRegistry.registrar(forPlugin: "DeviceWakelockChannel") {
      let devChannel = FlutterMethodChannel(
        name: "com.workspace180.socialmanager/device",
        binaryMessenger: devRegistrar.messenger()
      )
      devChannel.setMethodCallHandler { call, result in
        if call.method == "setKeepScreenOn" {
          let args = call.arguments as? [String: Any]
          let enabled = args?["enabled"] as? Bool ?? false
          DispatchQueue.main.async {
            UIApplication.shared.isIdleTimerDisabled = enabled
            result(true)
          }
        } else {
          result(FlutterMethodNotImplemented)
        }
      }
    }
  }
}
