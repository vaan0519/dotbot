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

    // Phone memory and free space, so the app can recommend an on-device model.
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "DotBotDevice") {
      let channel = FlutterMethodChannel(name: "dotbot/device", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        if call.method == "info" {
          let ram = Int64(ProcessInfo.processInfo.physicalMemory)
          var free: Int64 = 0
          if let values = try? URL(fileURLWithPath: NSHomeDirectory())
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
             let cap = values.volumeAvailableCapacityForImportantUsage {
            free = cap
          }
          result(["ram": ram, "free": free])
        } else {
          result(FlutterMethodNotImplemented)
        }
      }
    }
  }
}
