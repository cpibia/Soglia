import Foundation

/// The control socket protocol shared by sogliad and the app: one JSON
/// request per line, answered by one JSON response line.
public enum SogliaProtocol {
    public static let socketPath = "/var/run/soglia.sock"

    public static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    public static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

public struct SogliaRequest<Params: Codable & Sendable>: Codable, Sendable {
    public let method: String
    public let params: Params?

    public init(method: String, params: Params?) {
        self.method = method
        self.params = params
    }
}

public struct SogliaResponse<Value: Codable & Sendable>: Codable, Sendable {
    public let result: Value?
    public let error: String?

    public init(result: Value?, error: String?) {
        self.result = result
        self.error = error
    }
}

public struct NoParams: Codable, Sendable {
    public init() {}
}
