// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Glibc)
import Glibc
#endif
@testable import SpoolmanKit

#if canImport(Glibc)
/// A minimal RFC 6455 client over a POSIX socket, used only by the contract tests.
///
/// swift-corelibs-foundation's URLSession on Linux does not perform the websocket handshake
/// (it fails with a libcurl send error before sending a request), so the live test uses this
/// transport there. On Apple platforms the contract test uses `URLSessionWebSocketTransport`.
final class POSIXWebSocketTransport: WebSocketTransport, @unchecked Sendable {
    func connect(_ request: URLRequest) async throws -> any WebSocketChannel {
        guard let url = request.url, let host = url.host else { throw SpoolmanError.decoding("url") }
        let port = url.port ?? 80
        let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        inet_pton(AF_INET, host == "localhost" ? "127.0.0.1" : host, &addr.sin_addr)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin_connect(fd, $0) }
        }
        guard rc == 0 else { Glibc.close(fd); throw POSIXError(.ECONNREFUSED) }

        // URL.path drops a trailing slash, which Spoolman's root websocket requires.
        var path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? "/"
        if path.isEmpty { path = "/" }
        if let query = url.query { path += "?" + query }
        var lines = ["GET \(path) HTTP/1.1", "Host: \(host):\(port)", "Upgrade: websocket",
                     "Connection: Upgrade", "Sec-WebSocket-Version: 13",
                     "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ=="]
        for (name, value) in request.allHTTPHeaderFields ?? [:] {
            lines.append("\(name): \(value)")
        }
        let handshake = lines.joined(separator: "\r\n") + "\r\n\r\n"
        try Self.writeAll(fd, Array(handshake.utf8))
        var head = [UInt8]()
        while !(head.count >= 4 && Array(head.suffix(4)) == [13, 10, 13, 10]) {
            head.append(try Self.readByte(fd))
            if head.count > 16384 { Glibc.close(fd); throw POSIXError(.EPROTO) }
        }
        let text = String(decoding: head, as: UTF8.self)
        guard text.hasPrefix("HTTP/1.1 101") else {
            Glibc.close(fd)
            throw SpoolmanError.decoding("handshake: " + (text.split(separator: "\r\n").first ?? ""))
        }
        return POSIXChannel(fd: fd)
    }

    static func writeAll(_ fd: Int32, _ bytes: [UInt8]) throws {
        var sent = 0
        try bytes.withUnsafeBytes { buffer in
            while sent < bytes.count {
                let n = Glibc.send(fd, buffer.baseAddress! + sent, bytes.count - sent, Int32(MSG_NOSIGNAL))
                guard n > 0 else { throw POSIXError(.EPIPE) }
                sent += n
            }
        }
    }

    static func readByte(_ fd: Int32) throws -> UInt8 {
        var byte: UInt8 = 0
        let n = Glibc.recv(fd, &byte, 1, 0)
        guard n == 1 else { throw POSIXError(.ECONNRESET) }
        return byte
    }

    static func readExact(_ fd: Int32, _ count: Int) throws -> [UInt8] {
        var out = [UInt8](repeating: 0, count: count)
        var got = 0
        while got < count {
            let n = out.withUnsafeMutableBytes { Glibc.recv(fd, $0.baseAddress! + got, count - got, 0) }
            guard n > 0 else { throw POSIXError(.ECONNRESET) }
            got += n
        }
        return out
    }
}

private func Darwin_connect(_ fd: Int32, _ addr: UnsafePointer<sockaddr>) -> Int32 {
    Glibc.connect(fd, addr, socklen_t(MemoryLayout<sockaddr_in>.size))
}

final class POSIXChannel: WebSocketChannel, @unchecked Sendable {
    private let fd: Int32
    private let lock = NSLock()
    private var closed = false

    init(fd: Int32) { self.fd = fd }

    func receive() async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            Thread.detachNewThread { [self] in
                do {
                    continuation.resume(returning: try readMessage())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func readMessage() throws -> String {
        var message = [UInt8]()
        while true {
            let b0 = try POSIXWebSocketTransport.readByte(fd)
            let b1 = try POSIXWebSocketTransport.readByte(fd)
            let fin = b0 & 0x80 != 0
            let opcode = b0 & 0x0F
            var length = Int(b1 & 0x7F)
            if length == 126 {
                let ext = try POSIXWebSocketTransport.readExact(fd, 2)
                length = Int(ext[0]) << 8 | Int(ext[1])
            } else if length == 127 {
                let ext = try POSIXWebSocketTransport.readExact(fd, 8)
                length = ext.reduce(0) { $0 << 8 | Int($1) }
            }
            var mask: [UInt8] = []
            if b1 & 0x80 != 0 { mask = try POSIXWebSocketTransport.readExact(fd, 4) }
            var payload = try POSIXWebSocketTransport.readExact(fd, length)
            if !mask.isEmpty {
                for i in payload.indices { payload[i] ^= mask[i % 4] }
            }
            switch opcode {
            case 0x8:
                throw POSIXError(.ECONNRESET)
            case 0x9:
                try sendFrame(opcode: 0xA, payload: payload)
            case 0xA:
                continue
            default:
                message += payload
                if fin { return String(decoding: message, as: UTF8.self) }
            }
        }
    }

    private func sendFrame(opcode: UInt8, payload: [UInt8]) throws {
        var frame: [UInt8] = [0x80 | opcode]
        let mask: [UInt8] = [0x12, 0x34, 0x56, 0x78]
        if payload.count < 126 {
            frame.append(0x80 | UInt8(payload.count))
        } else {
            frame.append(0x80 | 126)
            frame.append(UInt8(payload.count >> 8))
            frame.append(UInt8(payload.count & 0xFF))
        }
        frame += mask
        frame += payload.enumerated().map { $0.element ^ mask[$0.offset % 4] }
        lock.lock(); defer { lock.unlock() }
        try POSIXWebSocketTransport.writeAll(fd, frame)
    }

    func close() {
        lock.lock(); defer { lock.unlock() }
        guard !closed else { return }
        closed = true
        shutdown(fd, Int32(SHUT_RDWR))
        Glibc.close(fd)
    }
}
#endif
