import Foundation
import Security
import SwiftUI
import os

enum RobotState: String, Decodable {
    case idle, working, happy, attention, error
}

private struct StateMessage: Decodable {
    let type: String
    let state: RobotState
}

private struct FaceSample: Encodable {
    let type = "face"
    let visible: Bool?
    let x: CGFloat?
    let y: CGFloat?

    init(_ point: CGPoint?) {
        visible = point == nil ? false : nil
        x = point?.x
        y = point?.y
    }
}

enum PairingToken {
    private static let key: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.localdeskrobot.Face",
        kSecAttrAccount as String: "robot-brain"
    ]

    static func load() -> String {
        var query = key
        query[kSecReturnData as String] = true
        var value: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &value) == errSecSuccess,
              let data = value as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func save(_ token: String) -> Bool {
        let data = Data(token.utf8)
        let status = SecItemUpdate(key as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status != errSecItemNotFound { return status == errSecSuccess }
        var item = key
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}

@MainActor
final class RobotConnection: ObservableObject {
    @Published private(set) var status = "未连接"
    @Published private(set) var state: RobotState = .idle
    private(set) var address: String
    private(set) var token: String
    private var session: URLSession?
    private var socket: URLSessionWebSocketTask?
    private var receiver: Task<Void, Never>?
    private var pendingSample: FaceSample?
    private var sending = false
    private var ready = false
    private let logger = Logger(subsystem: "com.localdeskrobot.Face", category: "link")

    init() {
        let env = ProcessInfo.processInfo.environment
        #if targetEnvironment(simulator)
        let fallback = "ws://127.0.0.1:18765/face"
        #else
        let fallback = ""
        #endif
        address = env["ROBOT_URL"] ?? UserDefaults.standard.string(forKey: "brainURL") ?? fallback
        token = env["ROBOT_TOKEN"] ?? PairingToken.load()
        // Deployment can save a supplied pairing once; ordinary test launches stay temporary.
        if env["ROBOT_SAVE_PAIRING"] == "1", let suppliedAddress = env["ROBOT_URL"],
           let suppliedToken = env["ROBOT_TOKEN"], Self.url(suppliedAddress) != nil,
           !suppliedToken.isEmpty, PairingToken.save(suppliedToken) {
            UserDefaults.standard.set(suppliedAddress, forKey: "brainURL")
            logger.info("Saved deployment pairing")
        }
    }

    static func url(_ value: String) -> URL? {
        guard let components = URLComponents(string: value), ["ws", "wss"].contains(components.scheme?.lowercased()),
              let host = components.host, !host.isEmpty, components.user == nil, components.password == nil,
              components.fragment == nil, components.query == nil, components.path == "/face" else { return nil }
        return components.url
    }

    func configure(address: String, token: String) -> Bool {
        guard Self.url(address) != nil, PairingToken.save(token) else { return false }
        self.address = address
        self.token = token
        UserDefaults.standard.set(address, forKey: "brainURL")
        connect()
        return true
    }

    func disconnect() {
        receiver?.cancel()
        receiver = nil
        closeSocket()
        status = "未连接"
        state = .idle
    }

    private func closeSocket() {
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        session?.invalidateAndCancel()
        session = nil
        pendingSample = nil
        sending = false
        ready = false
    }

    func connect() {
        disconnect()
        if ProcessInfo.processInfo.environment["ROBOT_OFFLINE"] == "1" {
            status = "离线预览"
            return
        }
        guard let url = Self.url(address), !token.isEmpty else {
            status = "请设置 Mac 地址和配对令牌"
            return
        }
        receiver = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                status = "正在连接"
                var request = URLRequest(url: url, timeoutInterval: 10)
                request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
                let session = URLSession(configuration: .ephemeral)
                self.session = session
                let link = session.webSocketTask(with: request)
                link.maximumMessageSize = 8_192
                socket = link
                link.resume()
                do {
                    while !Task.isCancelled {
                        let message = try await link.receive()
                        guard socket === link, !Task.isCancelled else { return }
                        let bytes: Data
                        switch message {
                        case .string(let text): bytes = Data(text.utf8)
                        case .data(let data): bytes = data
                        @unknown default: continue
                        }
                        guard let update = try? JSONDecoder().decode(StateMessage.self, from: bytes),
                              update.type == "state" else { continue }
                        if !ready {
                            ready = true
                            status = "已连接"
                            sendFace(nil)
                        }
                        state = update.state
                        logger.info("state=\(update.state.rawValue, privacy: .public)")
                    }
                } catch {
                    guard socket === link, !Task.isCancelled else { return }
                    status = "连接失败，正在重试"
                    state = .idle
                }
                guard socket === link else { return }
                closeSocket()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func sendFace(_ point: CGPoint?) {
        guard ready, let link = socket else { return }
        pendingSample = FaceSample(point)
        guard !sending else { return }
        sending = true
        Task {
            // A slow Wi-Fi link retains only the most recent camera position.
            while socket === link, let sample = pendingSample {
                pendingSample = nil
                do {
                    let bytes = try JSONEncoder().encode(sample)
                    try await link.send(.string(String(decoding: bytes, as: UTF8.self)))
                } catch {
                    if socket === link { link.cancel(with: .goingAway, reason: nil) }
                    break
                }
            }
            if socket === link { sending = false }
        }
    }
}
