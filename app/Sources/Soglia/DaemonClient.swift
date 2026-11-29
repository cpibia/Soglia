import Foundation
import SogliaKit

/// Calls sogliad off the main thread; the socket exchange itself is the
/// blocking client shared with the command line.
struct DaemonClient: Sendable {
    func call<Value: Codable & Sendable>(_ method: String, as type: Value.Type) async throws -> Value {
        try await background { try SocketClient.call(method, as: type) }
    }

    func call<Params: Codable & Sendable, Value: Codable & Sendable>(
        _ method: String, params: Params, as type: Value.Type
    ) async throws -> Value {
        try await background { try SocketClient.call(method, params: params, as: type) }
    }

    func status() async throws -> ControllerStatus {
        try await call("status", as: ControllerStatus.self)
    }

    func update(_ settings: ChargeSettings) async throws -> ControllerStatus {
        try await call("update", params: settings, as: ControllerStatus.self)
    }

    func setTopUp(_ active: Bool) async throws -> ControllerStatus {
        try await call("topUp", params: TopUpRequest(active: active), as: ControllerStatus.self)
    }

    private func background<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try work() })
            }
        }
    }
}
