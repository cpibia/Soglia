import Foundation

public struct SogliaError: LocalizedError, Sendable {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }

    public var errorDescription: String? { message }
}

/// A blocking client for the sogliad control socket, used by the CLI and,
/// off the main thread, by the app.
public enum SocketClient {
    private struct Ignored: Codable, Sendable {}

    public static func call<Value: Codable & Sendable>(
        _ method: String, as type: Value.Type, path: String = SogliaProtocol.socketPath, timeout: TimeInterval = 10
    ) throws -> Value {
        try call(method, params: NoParams?.none, as: type, path: path, timeout: timeout)
    }

    public static func call<Params: Codable & Sendable, Value: Codable & Sendable>(
        _ method: String, params: Params?, as type: Value.Type,
        path: String = SogliaProtocol.socketPath, timeout: TimeInterval = 10
    ) throws -> Value {
        let request = try SogliaProtocol.encoder.encode(SogliaRequest(method: method, params: params))
        let reply = try exchange(path: path, request: request, timeout: timeout)
        let response = try SogliaProtocol.decoder.decode(SogliaResponse<Value>.self, from: reply)
        if let error = response.error, !error.isEmpty {
            throw SogliaError(error)
        }
        guard let result = response.result else {
            throw SogliaError("risposta vuota da sogliad")
        }
        return result
    }

    static func exchange(path: String, request: Data, timeout: TimeInterval) throws -> Data {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw posixError("socket") }
        defer { close(fd) }

        var interval = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &interval, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &interval, socklen_t(MemoryLayout<timeval>.size))
        var noSignal: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))

        guard var address = SocketAddress.make(path) else {
            throw SogliaError("percorso del socket troppo lungo: \(path)")
        }
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            throw SogliaError("sogliad non risponde su \(path): \(String(cString: strerror(errno)))")
        }

        var payload = request
        payload.append(0x0A)
        try SocketIO.writeAll(fd, payload)
        return try SocketIO.readLine(fd)
    }

    private static func posixError(_ call: String) -> SogliaError {
        SogliaError("\(call): \(String(cString: strerror(errno)))")
    }
}

public enum SocketAddress {
    public static func make(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return address
    }
}

/// Line-oriented reads and writes shared by the client and the server.
public enum SocketIO {
    /// Requests and responses are small; anything larger is not ours.
    public static let maximumLine = 4 * 1024 * 1024

    public static func writeAll(_ fd: Int32, _ data: Data) throws {
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let written = write(fd, base.advanced(by: offset), raw.count - offset)
                guard written > 0 else { throw SogliaError("write: \(String(cString: strerror(errno)))") }
                offset += written
            }
        }
    }

    public static func readLine(_ fd: Int32) throws -> Data {
        var line = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while line.count < maximumLine {
            let count = read(fd, &buffer, buffer.count)
            if count < 0 { throw SogliaError("read: \(String(cString: strerror(errno)))") }
            if count == 0 { break }
            line.append(contentsOf: buffer[0..<count])
            if buffer[count - 1] == 0x0A { break }
        }
        return line
    }
}
