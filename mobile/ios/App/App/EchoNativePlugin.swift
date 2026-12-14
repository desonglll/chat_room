import AVFoundation
import Capacitor
import Foundation
import LocalAuthentication
import UIKit
import UserNotifications
import os

@objc(EchoNativePlugin)
public final class EchoNativePlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "EchoNativePlugin"
    public let jsName = "EchoNative"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "getSecureItem", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "setSecureItem", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "removeSecureItem", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "saveMediaToGallery", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "saveAndOpenFile", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "setPrivacyScreen", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "checkBiometrics", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "authenticateBiometric", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "setBadgeCount", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "clearChatNotifications", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "configureAudioSession", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "getDeviceInfo", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "configureComposer", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "setComposerText", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "focusComposer", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "blurComposer", returnType: CAPPluginReturnPromise),
    ]

    private let keychain = KeychainStore()
    private let logger = Logger(subsystem: "com.shinoda.chat", category: "EchoNative")

    @objc func getSecureItem(_ call: CAPPluginCall) {
        guard let key = call.getString("key"), !key.isEmpty else {
            call.reject("Missing key")
            return
        }
        do {
            let value = try keychain.get(key: key)
            call.resolve(["value": value as Any])
        } catch {
            logger.error("Keychain read failed: \(error.localizedDescription, privacy: .public)")
            call.reject("Keychain read failed")
        }
    }

    @objc func setSecureItem(_ call: CAPPluginCall) {
        guard let key = call.getString("key"), !key.isEmpty, let value = call.getString("value") else {
            call.reject("Missing key or value")
            return
        }
        do {
            try keychain.set(key: key, value: value)
            call.resolve()
        } catch {
            logger.error("Keychain write failed: \(error.localizedDescription, privacy: .public)")
            call.reject("Keychain write failed")
        }
    }

    @objc func removeSecureItem(_ call: CAPPluginCall) {
        guard let key = call.getString("key"), !key.isEmpty else {
            call.reject("Missing key")
            return
        }
        do {
            try keychain.remove(key: key)
            call.resolve()
        } catch {
            logger.error("Keychain delete failed: \(error.localizedDescription, privacy: .public)")
            call.reject("Keychain delete failed")
        }
    }

    @objc func saveMediaToGallery(_ call: CAPPluginCall) {
        guard let url = call.getString("url"), !url.isEmpty else {
            call.reject("Missing url")
            return
        }
        let fileName = call.getString("fileName") ?? ""
        let mimeType = call.getString("mimeType") ?? ""
        let authToken = call.getString("authToken")
        let isVideo = mimeType.hasPrefix("video/")
            || ["mp4", "mov", "m4v", "webm"].contains((fileName as NSString).pathExtension.lowercased())

        Task {
            do {
                let fileURL = try await NativeMediaSaver.downloadToTempFile(
                    urlString: url,
                    fileName: fileName,
                    authToken: authToken
                )
                defer { try? FileManager.default.removeItem(at: fileURL) }
                try await NativeMediaSaver.saveToPhotos(fileURL: fileURL, isVideo: isVideo)
                call.resolve(["saved": true])
            } catch {
                self.logger.error("Save media failed: \(error.localizedDescription, privacy: .public)")
                call.resolve(["saved": false])
            }
        }
    }

    @objc func saveAndOpenFile(_ call: CAPPluginCall) {
        guard let url = call.getString("url"), !url.isEmpty else {
            call.reject("Missing url")
            return
        }
        let fileName = call.getString("fileName") ?? "attachment"
        let authToken = call.getString("authToken")

        Task {
            do {
                let fileURL = try await NativeMediaSaver.downloadToTempFile(
                    urlString: url,
                    fileName: fileName,
                    authToken: authToken
                )
                await MainActor.run {
                    NativeMediaSaver.presentShareSheet(fileURL: fileURL, from: self.bridge?.viewController)
                }
                call.resolve(["shared": true])
            } catch {
                self.logger.error("Save/open file failed: \(error.localizedDescription, privacy: .public)")
                call.resolve(["shared": false])
            }
        }
    }

    @objc func setPrivacyScreen(_ call: CAPPluginCall) {
        let enabled = call.getBool("enabled") ?? false
        Task { @MainActor in
            if let vc = self.bridge?.viewController as? EchoViewController {
                vc.privacyScreenEnabled = enabled
            }
            call.resolve()
        }
    }

    @objc func checkBiometrics(_ call: CAPPluginCall) {
        let context = LAContext()
        var error: NSError?
        let available = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        let type: String = switch context.biometryType {
        case .faceID: "faceId"
        case .touchID: "touchId"
        default: available ? "biometric" : "none"
        }
        call.resolve(["available": available, "biometryType": type])
    }

    @objc func authenticateBiometric(_ call: CAPPluginCall) {
        let reason = call.getString("reason") ?? "Unlock Echo Chat"
        let context = LAContext()
        Task {
            do {
                let verified = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
                call.resolve(["verified": verified])
            } catch {
                call.resolve(["verified": false])
            }
        }
    }

    @objc func setBadgeCount(_ call: CAPPluginCall) {
        let count = max(0, call.getInt("count") ?? 0)
        Task {
            do {
                try await UNUserNotificationCenter.current().setBadgeCount(count)
            } catch {
                self.logger.debug("setBadgeCount skipped: \(error.localizedDescription, privacy: .public)")
            }
            call.resolve()
        }
    }

    @objc func clearChatNotifications(_ call: CAPPluginCall) {
        let tag = call.getString("tag")
        let center = UNUserNotificationCenter.current()
        if let tag, !tag.isEmpty {
            center.getDeliveredNotifications { notifications in
                let matching = notifications
                    .filter { $0.request.content.threadIdentifier == tag }
                    .map { $0.request.identifier }
                if !matching.isEmpty {
                    center.removeDeliveredNotifications(withIdentifiers: matching)
                }
                call.resolve()
            }
        } else {
            center.removeAllDeliveredNotifications()
            call.resolve()
        }
    }

    @objc func configureAudioSession(_ call: CAPPluginCall) {
        let mode = call.getString("mode") ?? "playback"
        let session = AVAudioSession.sharedInstance()
        do {
            if mode == "record" {
                try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
            } else {
                try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            }
            try session.setActive(true)
            call.resolve()
        } catch {
            logger.error("AVAudioSession config failed: \(error.localizedDescription, privacy: .public)")
            call.resolve()
        }
    }

    @objc func getDeviceInfo(_ call: CAPPluginCall) {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        Task { @MainActor in
            call.resolve([
                "platform": "ios",
                "appVersion": version,
                "buildNumber": build,
                "osVersion": UIDevice.current.systemVersion,
            ])
        }
    }

    @objc func configureComposer(_ call: CAPPluginCall) {
        let config = NativeComposerConfig(
            visible: call.getBool("visible") ?? false,
            chatId: call.getString("chatId"),
            text: call.getString("text"),
            placeholder: call.getString("placeholder") ?? "消息",
            mode: call.getString("mode") ?? "none",
            barTitle: call.getString("barTitle") ?? "",
            barBody: call.getString("barBody") ?? "",
            canSend: call.getBool("canSend") ?? true,
            canEdit: call.getBool("canEdit") ?? true,
            overLimit: call.getBool("overLimit") ?? false,
            charCounter: call.getString("charCounter") ?? "",
            emojiOpen: call.getBool("emojiOpen") ?? false,
            attachEnabled: call.getBool("attachEnabled") ?? true,
            theme: NativeComposerTheme.parse(call.getObject("theme"))
        )
        Task { @MainActor in
            (self.bridge?.viewController as? EchoViewController)?.rootHost?.configureComposer(config)
            call.resolve()
        }
    }

    @objc func setComposerText(_ call: CAPPluginCall) {
        let text = call.getString("text") ?? ""
        let selectionStart = call.getInt("selectionStart")
        let selectionEnd = call.getInt("selectionEnd")
        Task { @MainActor in
            (self.bridge?.viewController as? EchoViewController)?.rootHost?.setComposerText(
                text,
                selectionStart: selectionStart,
                selectionEnd: selectionEnd
            )
            call.resolve()
        }
    }

    @objc func focusComposer(_ call: CAPPluginCall) {
        Task { @MainActor in
            (self.bridge?.viewController as? EchoViewController)?.rootHost?.focusComposer()
            call.resolve()
        }
    }

    @objc func blurComposer(_ call: CAPPluginCall) {
        Task { @MainActor in
            (self.bridge?.viewController as? EchoViewController)?.rootHost?.blurComposer()
            call.resolve()
        }
    }

    func emitComposerTextChange(text: String, selectionStart: Int, selectionEnd: Int) {
        notifyListeners("composerTextChange", data: [
            "text": text,
            "selectionStart": selectionStart,
            "selectionEnd": selectionEnd,
        ])
    }

    func emitComposerSend(text: String) {
        notifyListeners("composerSend", data: ["text": text])
    }

    func emitComposerAction(action: String) {
        notifyListeners("composerAction", data: ["action": action])
    }

    func emitComposerHeightChange(height: Int, keyboardHeight: Int, keyboardOpen: Bool) {
        notifyListeners("composerHeightChange", data: [
            "height": height,
            "keyboardHeight": keyboardHeight,
            "keyboardOpen": keyboardOpen,
        ])
    }
}
