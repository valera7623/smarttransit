import ActivityKit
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
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "TripLiveActivity") else {
      return
    }
    let channel = FlutterMethodChannel(name: "smarttransit/live_activity", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any]
      let title = args?["title"] as? String ?? "Я в пути"
      let detail = args?["detail"] as? String ?? ""
      switch call.method {
      case "show":
        TripLiveActivityBridge.show(title: title, detail: detail, result: result)
      case "end":
        TripLiveActivityBridge.end(result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

/// Запуск и обновление Live Activity из Flutter. Ниже iOS 16.2 просто отвечает успехом.
enum TripLiveActivityBridge {
  static func show(title: String, detail: String, result: @escaping FlutterResult) {
    guard #available(iOS 16.2, *) else {
      result(nil)
      return
    }
    Task {
      await TripLiveActivityCenter.shared.show(title: title, detail: detail)
      result(nil)
    }
  }

  static func end(result: @escaping FlutterResult) {
    guard #available(iOS 16.2, *) else {
      result(nil)
      return
    }
    Task {
      await TripLiveActivityCenter.shared.end()
      result(nil)
    }
  }
}

@available(iOS 16.2, *)
final class TripLiveActivityCenter {
  static let shared = TripLiveActivityCenter()
  private var current: Activity<TripActivityAttributes>?

  func show(title: String, detail: String) async {
    let state = TripActivityAttributes.ContentState(title: title, detail: detail)
    if let current {
      await current.update(ActivityContent(state: state, staleDate: nil))
      return
    }
    for activity in Activity<TripActivityAttributes>.activities {
      current = activity
      await activity.update(ActivityContent(state: state, staleDate: nil))
      return
    }
    do {
      current = try Activity.request(
        attributes: TripActivityAttributes(name: "trip"),
        content: ActivityContent(state: state, staleDate: nil),
        pushType: nil
      )
    } catch {
      NSLog("SmartTransit live activity failed: \(error.localizedDescription)")
    }
  }

  func end() async {
    let state = TripActivityAttributes.ContentState(title: "Поездка завершена", detail: "")
    let activities = Activity<TripActivityAttributes>.activities
    for activity in activities {
      await activity.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .immediate)
    }
    if let current, !activities.contains(where: { $0.id == current.id }) {
      await current.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .immediate)
    }
    current = nil
  }
}
