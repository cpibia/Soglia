import Foundation
import SogliaKit

/// Serves the control socket: one request line, one response line, then the
/// connection closes. The socket belongs to root:admin with mode 0660, so only
/// administrators can read the state or change the limit.
final class ControlServer: @unchecked Sendable {
    private static let clientTimeout = 5

    private let path: String
    private let router: RequestRouter
    private let lock = NSLock()
    private var listener: Int32 = -1

    init(path: String = SogliaProtocol.socketPath, router: RequestRouter) {
        self.path = path
        self.router = router
    }

    func start() throws {
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Self.posixError("socket") }
        guard var address = SocketAddress.make(path) else {
            close(fd)
            throw SogliaError("percorso del socket troppo lungo: \(path)")
        }
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0 else {
            close(fd)
            throw Self.posixError("bind \(path)")
        }
        let adminGroup = getgrnam("admin")?.pointee.gr_gid ?? 80
        guard chown(path, 0, adminGroup) == 0, chmod(path, 0o660) == 0, listen(fd, 16) == 0 else {
            close(fd)
            unlink(path)
            throw Self.posixError("permessi del socket")
        }

        lock.withLock { listener = fd }
        let thread = Thread { [self] in acceptLoop(fd) }
        thread.name = "app.soglia.server"
        thread.start()
    }

    func stop() {
        lock.withLock {
            if listener >= 0 {
                close(listener)
                listener = -1
            }
        }
        unlink(path)
    }

    private func acceptLoop(_ fd: Int32) {
        while true {
            let client = accept(fd, nil, nil)
            guard client >= 0 else {
                if errno == EINTR || errno == ECONNABORTED { continue }
                return
            }
            DispatchQueue.global(qos: .userInitiated).async { [router] in
                Self.serve(client, router: router)
            }
        }
    }

    private static func serve(_ fd: Int32, router: RequestRouter) {
        defer { close(fd) }
        var interval = timeval(tv_sec: clientTimeout, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &interval, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &interval, socklen_t(MemoryLayout<timeval>.size))
        var noSignal: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))

        guard let line = try? SocketIO.readLine(fd), !line.isEmpty else { return }
        var reply = router.handle(line)
        reply.append(0x0A)
        try? SocketIO.writeAll(fd, reply)
    }

    private static func posixError(_ call: String) -> SogliaError {
        SogliaError("\(call): \(String(cString: strerror(errno)))")
    }
}

struct RequestRouter: Sendable {
    private struct Envelope: Decodable {
        let method: String
    }

    private struct Parameters<Value: Decodable>: Decodable {
        let params: Value?
    }

    let controller: Controller

    func handle(_ line: Data) -> Data {
        do {
            let method = try SogliaProtocol.decoder.decode(Envelope.self, from: line).method
            switch method {
            case "status":
                return try success(controller.status())
            case "history":
                let request = try parameters(HistoryRequest.self, from: line)
                return try success(controller.history(hours: request.hours))
            case "events":
                return try success(controller.recentEvents())
            case "update":
                let settings = try parameters(ChargeSettings.self, from: line)
                return try success(controller.update(settings))
            case "topUp":
                let request = try parameters(TopUpRequest.self, from: line)
                return try success(controller.setTopUp(request.active))
            case "diagnostics":
                return try success(controller.diagnostics())
            case "version":
                return try success(controller.version)
            default:
                return failure("metodo sconosciuto: \(method)")
            }
        } catch {
            return failure(error.localizedDescription)
        }
    }

    private func parameters<Value: Decodable>(_ type: Value.Type, from line: Data) throws -> Value {
        guard let value = try SogliaProtocol.decoder.decode(Parameters<Value>.self, from: line).params else {
            throw SogliaError("parametri mancanti")
        }
        return value
    }

    private func success<Value: Codable & Sendable>(_ value: Value) throws -> Data {
        try SogliaProtocol.encoder.encode(SogliaResponse(result: value, error: nil))
    }

    private func failure(_ message: String) -> Data {
        (try? SogliaProtocol.encoder.encode(SogliaResponse<NoParams>(result: nil, error: message))) ?? Data()
    }
}
