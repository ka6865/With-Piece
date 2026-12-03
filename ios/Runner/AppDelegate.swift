import Flutter
import ImageIO
import Photos
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // 앱을 보고 있을 때도 상대 소식 배너를 띄운다
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // 알림 권한을 받으면 APNs 기기 토큰을 16진 문자열로 돌려준다. 거절하면 nil이다
  private var pendingPushResult: FlutterResult?

  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    pendingPushResult?(deviceToken.map { String(format: "%02x", $0) }.joined())
    pendingPushResult = nil
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
  }

  override func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    pendingPushResult?(FlutterError(code: "push_register", message: error.localizedDescription, details: nil))
    pendingPushResult = nil
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .list, .sound])
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "HeicEncoderPlugin") {
      HeicEncoderPlugin.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "PhotoExport") {
      let channel = FlutterMethodChannel(
        name: "kr.wooripiece/photo_export", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        guard call.method == "save",
          let bytes = (call.arguments as? FlutterStandardTypedData)?.data
        else {
          result(FlutterError(code: "bad_args", message: nil, details: nil))
          return
        }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
          guard status == .authorized || status == .limited else {
            result(FlutterError(code: "photo_permission", message: nil, details: nil))
            return
          }
          PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, data: bytes, options: nil)
          } completionHandler: { success, error in
            if success { result(nil) }
            else { result(FlutterError(code: "photo_save", message: error?.localizedDescription, details: nil)) }
          }
        }
      }
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "PushRegistration") {
      let channel = FlutterMethodChannel(
        name: "kr.wooripiece/push", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { [weak self] call, result in
        guard call.method == "register" else {
          result(FlutterMethodNotImplemented)
          return
        }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) {
          granted, _ in
          DispatchQueue.main.async {
            guard granted else {
              result(nil)
              return
            }
            self?.pendingPushResult?(nil)
            self?.pendingPushResult = result
            UIApplication.shared.registerForRemoteNotifications()
          }
        }
      }
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ScanCacheDirectory") {
      let channel = FlutterMethodChannel(
        name: "kr.wooripiece/scan_cache", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        guard call.method == "directory" else {
          result(FlutterMethodNotImplemented)
          return
        }
        do {
          let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true)
          result(try ScanCacheDirectory.prepare(in: support).path)
        } catch {
          result(FlutterError(code: "scan_cache_directory", message: nil, details: nil))
        }
      }
    }
  }
}

enum ScanCacheDirectory {
  static func prepare(in support: URL) throws -> URL {
    var directory = support.appendingPathComponent("scan_snapshots", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    // 사귄 날 이전을 포함한 스캔 집계도 백업에 들어가지 않아야 한다.
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try directory.setResourceValues(values)
    return directory
  }
}

// 사진을 축소해 HEIC로 다시 쓴다(설계 8.1.1). 원본 속성을 복사하지 않으므로
// GPS와 기기 정보가 결과에 남지 않는다. 별도 파일로 두면 Xcode 프로젝트 파일을
// 손으로 고쳐야 해서 AppDelegate와 같은 파일에 둔다
final class HeicEncoderPlugin: NSObject, FlutterPlugin {
  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "kr.wooripiece/heic", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(HeicEncoderPlugin(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let args = call.arguments as? [String: Any],
      let source = (args["source"] as? FlutterStandardTypedData)?.data
    else {
      result(FlutterError(code: "bad_args", message: nil, details: nil))
      return
    }
    switch call.method {
    case "encode":
      // JPEG는 HEIC를 쓸 수 없는 기기의 폴백이다(설계 8.1.1)
      let type = (args["format"] as? String) == "jpeg" ? "public.jpeg" : "public.heic"
      guard let maxSide = args["maxSide"] as? Int, let quality = args["quality"] as? Int else {
        result(FlutterError(code: "bad_args", message: nil, details: nil))
        return
      }
      DispatchQueue.global(qos: .userInitiated).async {
        let encoded = Self.encode(source, maxSide: maxSide, quality: quality, type: type)
        DispatchQueue.main.async {
          if let encoded {
            result(FlutterStandardTypedData(bytes: encoded))
          } else {
            result(FlutterError(code: "unsupported", message: "HEIC 인코딩 실패", details: nil))
          }
        }
      }
    case "inspect":
      guard let image = CGImageSourceCreateWithData(source as CFData, nil),
        let props = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any]
      else {
        result(FlutterError(code: "bad_image", message: nil, details: nil))
        return
      }
      result([
        "width": props[kCGImagePropertyPixelWidth] as? Int ?? 0,
        "height": props[kCGImagePropertyPixelHeight] as? Int ?? 0,
        "hasGps": props[kCGImagePropertyGPSDictionary] != nil,
      ])
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  static func encode(_ data: Data, maxSide: Int, quality: Int, type: String) -> Data? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    let thumbnailOptions: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: maxSide,
    ]
    guard
      let image = CGImageSourceCreateThumbnailAtIndex(
        source, 0, thumbnailOptions as CFDictionary)
    else { return nil }
    let output = NSMutableData()
    guard
      let destination = CGImageDestinationCreateWithData(
        output, type as CFString, 1, nil)
    else { return nil }
    let properties: [CFString: Any] = [
      kCGImageDestinationLossyCompressionQuality: Double(quality) / 100
    ]
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { return nil }
    return output as Data
  }
}
