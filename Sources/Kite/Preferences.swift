import SwiftUI
import AVFoundation
import Security
import KiteCore

enum Vault {
    static func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "app.kite.desktop",
         kSecAttrAccount as String: key]
    }
    static func load(_ key: String) -> String {
        var q = query(key)
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let bytes = result as? Data else { return "" }
        return String(decoding: bytes, as: UTF8.self)
    }
    static func save(_ key: String, _ value: String) throws {
        var q = query(key)
        let bytes = [kSecValueData as String: Data(value.utf8)]
        var status: OSStatus
        if value.isEmpty {
            status = SecItemDelete(q as CFDictionary)
            if status == errSecItemNotFound { return }
        } else {
            status = SecItemUpdate(q as CFDictionary, bytes as CFDictionary)
            if status == errSecItemNotFound {
                q.merge(bytes) { _, new in new }
                status = SecItemAdd(q as CFDictionary, nil)
            }
        }
        guard status == errSecSuccess else { throw Issue.hint("钥匙串写入失败（\(status)）") }
    }
}

@MainActor final class Preferences: ObservableObject {
    static let standardModel = "doubao-seed-2-2-turbo-261215"
    var voice = Vault.load("Speech")
    var ark = Vault.load("Ark")
    @AppStorage("model") var model = standardModel
    @AppStorage("vision") var vision = false
    @AppStorage("readAloud") var readAloud = false
    @AppStorage("early") var early = true
}

struct SettingsView: View {
    @ObservedObject var settings: Preferences
    var dismiss: () -> Void
    @State private var voice = ""
    @State private var ark = ""
    @State private var model = ""
    @State private var error = ""
    @State private var microphone = false
    @State private var screen = false
    @State private var control = false

    func refresh() {
        microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        screen = CGPreflightScreenCaptureAccess()
        control = AXIsProcessTrusted()
    }

    private func permission(_ name: String, _ granted: Bool, _ anchor: String, _ request: @escaping () -> Void) -> some View {
        HStack {
            Text(name)
            Spacer()
            if granted { Image(systemName: "checkmark").foregroundStyle(.secondary).accessibilityLabel("已允许") }
            else {
                Button("允许…") {
                    request()
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + anchor) {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    SecureField("语音 API Key", text: $voice, prompt: Text("识别与朗读"))
                    SecureField("方舟 API Key", text: $ark, prompt: Text("对话与视觉"))
                    TextField("视觉模型", text: $model)
                } header: {
                    HStack {
                        Text("火山引擎")
                        Spacer()
                        Link("语音控制台", destination: URL(string: "https://console.volcengine.com/speech/app")!)
                        Link("方舟控制台", destination: URL(string: "https://console.volcengine.com/ark/region:cn-beijing/apiKey")!)
                    }
                } footer: {
                    Text("密钥保存在此 Mac 的钥匙串。语音和指令通过按量 API 处理。")
                }
                Section {
                    Toggle("朗读回答", isOn: $settings.readAloud)
                    Toggle("说话时提前打开应用", isOn: $settings.early)
                    Toggle("按需共享前台窗口", isOn: $settings.vision)
                } footer: {
                    Text("开启共享后，每步可向方舟发送前台窗口截图。切换应用前请留意敏感内容。")
                }
                Section("系统权限") {
                    permission("麦克风", microphone, "Microphone") { AVCaptureDevice.requestAccess(for: .audio) { _ in } }
                    permission("录屏", screen, "ScreenCapture") { _ = CGRequestScreenCaptureAccess() }
                    permission("辅助功能", control, "Accessibility") {
                        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt":true] as CFDictionary)
                    }
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Text(error.isEmpty ? "⌥ 空格唤起 · Esc 停止" : error).foregroundStyle(.secondary).font(.callout)
                Spacer()
                Button("完成") {
                    do {
                        let v = voice.trimmingCharacters(in: .whitespacesAndNewlines)
                        let a = ark.trimmingCharacters(in: .whitespacesAndNewlines)
                        if v != settings.voice { try Vault.save("Speech", v); settings.voice = v }
                        if a != settings.ark { try Vault.save("Ark", a); settings.ark = a }
                        settings.model = model.isEmpty ? Preferences.standardModel : model
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }.keyboardShortcut(.defaultAction)
            }.padding(16)
        }
        .frame(width: 470, height: 554)
        .onAppear { voice = settings.voice; ark = settings.ark; model = settings.model; refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }
}
