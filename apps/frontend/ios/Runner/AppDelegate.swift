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
