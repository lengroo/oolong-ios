import Foundation
import CommonCrypto
import Security
import Compression
import Network

/// Private messages over the IM websocket: one connection, 9-byte frame
/// headers, protobuf payloads, AES-256-ECB frame encryption keyed by a
/// per-connection secret the handshake sends RSA-encrypted. Conversations
/// are derived locally from one big group's incremental pull; the server
/// has no conversation-list call. Ported from upstream's im/ + data/
/// privatemessage/ (1.1.0-alpha).

struct PrivateMessageItem: Identifiable, Codable, Equatable {
    var id: Int64
    var peerId: Int64
    var fromMe: Bool
    var type: Int
    var text: String
    var picture: String?
    var pictureWidth: Int = 0
    var pictureHeight: Int = 0
    var time: Int64
}

struct PrivateChat: Identifiable, Codable, Equatable {
    var peerId: Int64
    var name: String = ""
    var nameShow: String = ""
    var portrait: String = ""
    var readUpTo: Int64 = 0
    var reportedUpTo: Int64 = 0
    var deletedUpTo: Int64 = 0
    var peerReadUpTo: Int64 = 0

    var id: Int64 { peerId }
    var displayName: String { nameShow.isEmpty ? name : nameShow }
    var portraitURL: URL? {
        if portrait.hasPrefix("http") { return URL(string: portrait) }
        guard !portrait.isEmpty else { return nil }
        return URL(string: "http://tb.himg.baidu.com/sys/portrait/item/\(portrait)")
    }
}

struct PrivateOutboxItem: Identifiable, Codable, Equatable {
    var recordId: Int64
    var peerId: Int64
    var text: String
    var time: Int64
    var failed: Bool = false
    var reason: String?

    var id: Int64 { -recordId }
}

enum PrivateMessageError: LocalizedError {
    case server(Int, String)
    case connection(String)
    case notLoggedIn

    var errorDescription: String? {
        switch self {
        case .server(_, let message): return message.isEmpty ? "私信服务器拒绝了请求" : message
        case .connection(let message): return message
        case .notLoggedIn: return "还没有登录"
        }
    }
}

// MARK: - Frame cipher

/// PBKDF2-HMAC-SHA1(secret, fixed salt, 5, 32) as the AES-256-ECB key.
struct ImCipher {
    let secret: [UInt8]
    private let key: [UInt8]

    init() {
        var bytes = [UInt8](repeating: 0, count: 31)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        secret = bytes
        let salt: [UInt8] = [0xa4, 0x0b, 0xc8, 0x34, 0xd6, 0x95, 0xf3, 0x13]
        var derived = [UInt8](repeating: 0, count: 32)
        _ = bytes.withUnsafeBytes { password in
            salt.withUnsafeBufferPointer { saltBuffer in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    password.baseAddress?.assumingMemoryBound(to: Int8.self), bytes.count,
                    saltBuffer.baseAddress, salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1),
                    5, &derived, derived.count
                )
            }
        }
        key = derived
    }

    func encrypt(_ payload: [UInt8]) -> [UInt8]? { crypt(payload, encrypt: true) }
    func decrypt(_ payload: [UInt8]) -> [UInt8]? { crypt(payload, encrypt: false) }

    private func crypt(_ payload: [UInt8], encrypt: Bool) -> [UInt8]? {
        var output = [UInt8](repeating: 0, count: payload.count + kCCBlockSizeAES128)
        var moved = 0
        let status = CCCrypt(
            CCOperation(encrypt ? kCCEncrypt : kCCDecrypt),
            CCAlgorithm(kCCAlgorithmAES),
            CCOptions(kCCOptionECBMode | kCCOptionPKCS7Padding),
            key, key.count, nil,
            payload, payload.count,
            &output, output.count, &moved
        )
        guard status == kCCSuccess else { return nil }
        return Array(output.prefix(moved))
    }

    /// The secret under the server's RSA public key (PKCS#1 v1.5).
    func encryptedSecret() -> [UInt8]? {
        let spki = Data(base64Encoded: "MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAwQpwBZxXJV/JVRF/uNfyMSdu7YWwRNLM8+2xbniGp2iIQHOikPpTYQjlQgMi1uvq1kZpJ32rHo3hkwjy2l0lFwr3u4Hk2Wk7vnsqYQjAlYlK0TCzjpmiI+OiPOUNVtbWHQiLiVqFtzvpvi4AU7C1iKGvc/4IS45WjHxeScHhnZZ7njS4S1UgNP/GflRIbzgbBhyZ9kEW5/OO5YfG1fy6r4KSlDJw4o/mw5XhftyIpL+5ZBVBC6E1EIiP/dd9AbK62VV1PByfPMHMixpxI3GM2qwcmFsXcCcgvUXJBa9k6zP8dDQ3csCM2QNT+CQAOxthjtp/TFWaD7MzOdsIYb3THwIDAQAB") ?? Data()
        // iOS wants the bare PKCS#1 key: strip the 24-byte SPKI header.
        let raw = spki.dropFirst(24)
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits as String: 2048,
        ]
        guard let key = SecKeyCreateWithData(Data(raw) as CFData, attributes as CFDictionary, nil),
              let encrypted = SecKeyCreateEncryptedData(
                key, .rsaEncryptionPKCS1, Data(secret) as CFData, nil
              ) else { return nil }
        return [UInt8](encrypted as Data)
    }
}

/// Gunzip for the frames the server compresses inside the encryption.
enum ImGunzip {
    static func decompress(_ data: [UInt8]) -> [UInt8]? {
        guard data.count > 18, data[0] == 0x1f, data[1] == 0x8b else { return nil }
        var offset = 10
        let flags = data[3]
        if flags & 0x04 != 0 {
            guard offset + 2 <= data.count else { return nil }
            let length = Int(data[offset]) | Int(data[offset + 1]) << 8
            offset += 2 + length
        }
        if flags & 0x08 != 0 {
            while offset < data.count, data[offset] != 0 { offset += 1 }
            offset += 1
        }
        if flags & 0x10 != 0 {
            while offset < data.count, data[offset] != 0 { offset += 1 }
            offset += 1
        }
        if flags & 0x02 != 0 { offset += 2 }
        guard offset < data.count - 8 else { return nil }
        let body = Array(data[offset..<(data.count - 8)])
        var output = [UInt8](repeating: 0, count: max(body.count * 8, 65536))
        let written = body.withUnsafeBufferPointer { source in
            output.withUnsafeMutableBufferPointer { destination in
                compression_decode_buffer(
                    destination.baseAddress!, destination.count,
                    source.baseAddress!, body.count,
                    nil, COMPRESSION_ZLIB
                )
            }
        }
        guard written > 0 else { return nil }
        return Array(output.prefix(written))
    }
}

// MARK: - WebSocket transport

/// Hand-rolled WebSocket over plain TCP. The Tieba IM server echoes
/// `Sec-WebSocket-Extensions: im_version=2.3` in its 101 response; that
/// unknown-extension echo is invalid and URLSessionWebSocketTask rejects
/// the handshake (NSURLErrorBadServerResponse) with no way to ignore it.
/// Upstream Android strips the header in an OkHttp interceptor; here we
/// speak just enough RFC 6455 ourselves and ignore the echo.
final class ImSocket: @unchecked Sendable {
    var onMessage: (([UInt8]) -> Void)?
    var onClose: ((Error?) -> Void)?

    private let queue = DispatchQueue(label: "oolong.im.socket")
    private var connection: NWConnection?
    private var buffer: [UInt8] = []
    private var fragment: [UInt8] = []
    private var fragmenting = false
    private var handshakeDone = false
    private var closed = false
    private var connectContinuation: CheckedContinuation<Void, Error>?
    private var connectTimeout: DispatchWorkItem?

    func connect() async throws {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                self.connectContinuation = continuation
                let timeout = DispatchWorkItem { [weak self] in
                    self?.failConnect(PrivateMessageError.connection("私信连接超时"))
                }
                self.connectTimeout = timeout
                self.queue.asyncAfter(deadline: .now() + 10, execute: timeout)

                let connection = NWConnection(
                    host: NWEndpoint.Host("im.tieba.baidu.com"),
                    port: NWEndpoint.Port(rawValue: 8000)!,
                    using: .tcp
                )
                self.connection = connection
                connection.stateUpdateHandler = { [weak self] state in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.sendUpgradeRequest()
                    case .failed(let error):
                        self.transportFailed(error)
                    case .cancelled:
                        self.transportFailed(nil)
                    default:
                        break
                    }
                }
                connection.start(queue: self.queue)
            }
        }
    }

    func send(_ payload: [UInt8]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                guard let connection = self.connection, !self.closed else {
                    continuation.resume(throwing: PrivateMessageError.connection("私信未连接"))
                    return
                }
                connection.send(content: Data(Self.frame(opcode: 0x2, payload: payload)),
                                completion: .contentProcessed { error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                })
            }
        }
    }

    func close() {
        queue.async {
            self.closed = true
            self.connectTimeout?.cancel()
            self.connection?.cancel()
            self.connection = nil
            // A connect still in flight must not hang forever: its
            // continuation would otherwise never resume (the timeout
            // that could have fired it was just cancelled above).
            self.failConnect(PrivateMessageError.connection("私信连接已关闭"))
        }
    }

    // MARK: Handshake

    private func sendUpgradeRequest() {
        var keyBytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, keyBytes.count, &keyBytes)
        let key = Data(keyBytes).base64EncodedString()
        let request = "GET / HTTP/1.1\r\n"
            + "Host: im.tieba.baidu.com:8000\r\n"
            + "Upgrade: websocket\r\n"
            + "Connection: Upgrade\r\n"
            + "Sec-WebSocket-Key: \(key)\r\n"
            + "Sec-WebSocket-Version: 13\r\n"
            + "Sec-WebSocket-Extensions: im_version=2.3\r\n"
            + "\r\n"
        connection?.send(content: Data(request.utf8), completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            if let error {
                self.transportFailed(error)
            } else {
                self.receiveMore()
            }
        })
    }

    private func receiveMore() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.buffer.append(contentsOf: [UInt8](data))
                self.drainBuffer()
            }
            if let error {
                self.transportFailed(error)
                return
            }
            if isComplete {
                self.transportFailed(nil)
                return
            }
            if !self.closed {
                self.receiveMore()
            }
        }
    }

    private func drainBuffer() {
        if !handshakeDone {
            guard let headerEnd = Self.headerEnd(in: buffer) else { return }
            let header = String(decoding: buffer[..<headerEnd], as: UTF8.self)
            buffer.removeFirst(headerEnd + 4)
            let statusLine = header.split(separator: "\r\n").first.map(String.init) ?? ""
            guard statusLine.contains(" 101") else {
                failConnect(PrivateMessageError.connection("私信服务器拒绝了连接"))
                connection?.cancel()
                return
            }
            // The echoed Sec-WebSocket-Extensions header is ignored on
            // purpose; that echo is why URLSession cannot be used here.
            handshakeDone = true
            connectTimeout?.cancel()
            connectContinuation?.resume()
            connectContinuation = nil
        }
        while let frame = nextFrame() {
            handle(frame)
            if closed { return }
        }
    }

    private static func headerEnd(in bytes: [UInt8]) -> Int? {
        guard bytes.count >= 4 else { return nil }
        for i in 0...(bytes.count - 4) where bytes[i] == 0x0D && bytes[i + 1] == 0x0A && bytes[i + 2] == 0x0D && bytes[i + 3] == 0x0A {
            return i
        }
        return nil
    }

    // MARK: Frames

    private struct Frame {
        var fin: Bool
        var opcode: UInt8
        var payload: [UInt8]
    }

    private func nextFrame() -> Frame? {
        guard buffer.count >= 2 else { return nil }
        let fin = buffer[0] & 0x80 != 0
        let opcode = buffer[0] & 0x0F
        let masked = buffer[1] & 0x80 != 0
        var length = Int(buffer[1] & 0x7F)
        var offset = 2
        if length == 126 {
            guard buffer.count >= offset + 2 else { return nil }
            length = Int(buffer[offset]) << 8 | Int(buffer[offset + 1])
            offset += 2
        } else if length == 127 {
            guard buffer.count >= offset + 8 else { return nil }
            var value: UInt64 = 0
            for i in 0..<8 { value = value << 8 | UInt64(buffer[offset + i]) }
            guard value <= 64 * 1024 * 1024 else {
                transportFailed(PrivateMessageError.connection("私信帧过大"))
                return nil
            }
            length = Int(value)
            offset += 8
        }
        var mask: [UInt8] = []
        if masked {
            guard buffer.count >= offset + 4 else { return nil }
            mask = Array(buffer[offset..<(offset + 4)])
            offset += 4
        }
        guard buffer.count >= offset + length else { return nil }
        var payload = Array(buffer[offset..<(offset + length)])
        if masked {
            for i in payload.indices { payload[i] ^= mask[i % 4] }
        }
        buffer.removeFirst(offset + length)
        return Frame(fin: fin, opcode: opcode, payload: payload)
    }

    private func handle(_ frame: Frame) {
        switch frame.opcode {
        case 0x0: // continuation
            fragment.append(contentsOf: frame.payload)
            if frame.fin {
                let message = fragment
                fragment = []
                fragmenting = false
                deliver(message)
            }
        case 0x1, 0x2: // text / binary
            if frame.fin {
                deliver(frame.payload)
            } else {
                fragment = frame.payload
                fragmenting = true
            }
        case 0x8: // close
            transportFailed(nil)
        case 0x9: // ping -> pong
            connection?.send(content: Data(Self.frame(opcode: 0xA, payload: frame.payload)),
                             completion: .contentProcessed { _ in })
        default:
            break // pong and anything else: ignore
        }
        _ = fragmenting
    }

    private func deliver(_ message: [UInt8]) {
        let handler = onMessage
        Task { @MainActor in handler?(message) }
    }

    private static func frame(opcode: UInt8, payload: [UInt8]) -> [UInt8] {
        var mask = [UInt8](repeating: 0, count: 4)
        _ = SecRandomCopyBytes(kSecRandomDefault, mask.count, &mask)
        var out: [UInt8] = [0x80 | opcode]
        if payload.count < 126 {
            out.append(0x80 | UInt8(payload.count))
        } else if payload.count <= 0xFFFF {
            out.append(0x80 | 126)
            out.append(UInt8(payload.count >> 8))
            out.append(UInt8(payload.count & 0xFF))
        } else {
            out.append(0x80 | 127)
            let length = UInt64(payload.count)
            for shift in stride(from: 56, through: 0, by: -8) {
                out.append(UInt8((length >> UInt64(shift)) & 0xFF))
            }
        }
        out.append(contentsOf: mask)
        for (index, byte) in payload.enumerated() {
            out.append(byte ^ mask[index % 4])
        }
        return out
    }

    // MARK: Failure

    private func failConnect(_ error: Error) {
        connectTimeout?.cancel()
        if let continuation = connectContinuation {
            connectContinuation = nil
            continuation.resume(throwing: error)
        }
    }

    private func transportFailed(_ error: Error?) {
        guard !closed else { return }
        closed = true
        connectTimeout?.cancel()
        connection?.cancel()
        connection = nil
        if connectContinuation != nil {
            failConnect(error ?? PrivateMessageError.connection("私信连接已关闭"))
            return
        }
        let handler = onClose
        Task { @MainActor in handler?(error) }
    }
}

// MARK: - Connection

/// One IM websocket session: handshake, then encrypted request/response
/// frames matched by requestId; unmatched frames are server pushes.
@MainActor
final class ImConnection {
    struct Group {
        var groupId: Int64
        var groupType: Int
        var lastMsgId: Int64
    }

    private(set) var userId: Int64 = 0
    private(set) var groups: [Group] = []

    private var socket: ImSocket?
    private var cipher: ImCipher?
    private var pending: [Int32: CheckedContinuation<[UInt8], Error>] = [:]
    private var nextRequestId: Int32 = Int32(Date().timeIntervalSince1970)
    var onPush: ((Int64) -> Void)?
    var onDisconnect: ((Error?) -> Void)?

    private var cuidField: String {
        "\(TiebaClient.shared.params.deviceIdentity.cuid)|com.baidu.tieba22.10.1.0"
    }

    func connect() async throws {
        guard socket == nil else { return }
        guard let session = SessionStore.shared.session else {
            throw PrivateMessageError.notLoggedIn
        }
        let cipher = ImCipher()
        guard let encryptedSecret = cipher.encryptedSecret() else {
            throw PrivateMessageError.connection("私信密钥生成失败")
        }
        let socket = ImSocket()
        socket.onMessage = { [weak self] message in
            self?.handleFrame(message)
        }
        socket.onClose = { [weak self] error in
            self?.handleDisconnect(error, from: socket)
        }
        self.socket = socket
        do {
            try await socket.connect()
        } catch {
            if self.socket === socket { self.socket = nil }
            throw error
        }

        var data = ProtoWriter()
        data.string(1, session.bduss)
        data.string(2, Self.deviceJSON())
        data.bytes(3, encryptedSecret)
        data.string(12, session.stoken ?? "")
        var handshake = ProtoWriter()
        handshake.string(1, cuidField)
        handshake.message(2, data.data)

        let payload: [UInt8]
        do {
            payload = try await sendFrame(cmd: 1001, payload: handshake.data, encrypted: false)
        } catch {
            close()
            throw error
        }
        let parsed = Self.parseHandshake(payload)
        if let error = parsed.error { close(); throw error }
        guard parsed.userId != 0, parsed.available == parsed.userId else {
            close()
            throw PrivateMessageError.connection("私信服务器拒绝了这个账号")
        }
        userId = parsed.userId
        groups = parsed.groups
        self.cipher = cipher
    }

    func close() {
        socket?.close()
        socket = nil
        cipher = nil
        let waiting = pending
        pending = [:]
        for continuation in waiting.values {
            continuation.resume(throwing: PrivateMessageError.connection("私信连接已关闭"))
        }
    }

    var isConnected: Bool { socket != nil && cipher != nil }

    func request(cmd: Int32, payload: [UInt8]) async throws -> [UInt8] {
        try await sendFrame(cmd: cmd, payload: payload, encrypted: true)
    }

    private func sendFrame(cmd: Int32, payload: [UInt8], encrypted: Bool) async throws -> [UInt8] {
        guard let socket else { throw PrivateMessageError.connection("私信未连接") }
        nextRequestId += 1
        let requestId = nextRequestId
        var body = payload
        var flag: UInt8 = 0x08
        if encrypted {
            guard let cipher, let sealed = cipher.encrypt(payload) else {
                throw PrivateMessageError.connection("私信加密失败")
            }
            body = sealed
            flag = 0x88
        }
        var frame: [UInt8] = [flag]
        frame.append(contentsOf: Self.bigEndian(cmd))
        frame.append(contentsOf: Self.bigEndian(requestId))
        frame.append(contentsOf: body)
        return try await withCheckedThrowingContinuation { continuation in
            pending[requestId] = continuation
            Task { @MainActor [weak self] in
                do {
                    try await socket.send(frame)
                } catch {
                    if let waiting = self?.pending.removeValue(forKey: requestId) {
                        waiting.resume(throwing: error)
                    }
                }
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                if let waiting = self?.pending.removeValue(forKey: requestId) {
                    waiting.resume(throwing: PrivateMessageError.connection("私信请求超时"))
                }
            }
        }
    }

    private func handleDisconnect(_ failure: Error?, from source: ImSocket) {
        guard socket === source else { return }
        socket = nil
        cipher = nil
        let waiting = pending
        pending = [:]
        for continuation in waiting.values {
            continuation.resume(throwing: failure ?? PrivateMessageError.connection("私信连接已关闭"))
        }
        onDisconnect?(failure)
    }

    private func handleFrame(_ frame: [UInt8]) {
        guard frame.count >= 9 else { return }
        let flag = frame[0]
        let cmd = Self.readBigEndian(frame, at: 1)
        let requestId = Self.readBigEndian(frame, at: 5)
        var payload = Array(frame.dropFirst(9))
        if flag & 0x80 != 0 {
            guard let cipher, let opened = cipher.decrypt(payload) else { return }
            payload = opened
        }
        if flag & 0x40 != 0 {
            guard let opened = ImGunzip.decompress(payload) else { return }
            payload = opened
        }
        if let continuation = pending.removeValue(forKey: requestId) {
            continuation.resume(returning: payload)
        } else if cmd == 202006 {
            // PushNotify: multiMsg 2 -> data 2 -> groupId 1. A push only
            // says "something new, pull it"; the content comes by pulling.
            var reader = ProtoReader(payload)
            while let tag = reader.nextTag() {
                guard tag.field == 2, tag.wire == .lengthDelimited else {
                    reader.skip(tag.wire)
                    continue
                }
                var entry = ProtoReader(reader.readBytes())
                while let nested = entry.nextTag() {
                    guard nested.field == 2, nested.wire == .lengthDelimited else {
                        entry.skip(nested.wire)
                        continue
                    }
                    var info = ProtoReader(entry.readBytes())
                    while let leaf = info.nextTag() {
                        if leaf.field == 1, leaf.wire == .varint {
                            onPush?(Int64(bitPattern: info.readVarint()))
                        } else {
                            info.skip(leaf.wire)
                        }
                    }
                }
            }
        }
    }

    private static func bigEndian(_ value: Int32) -> [UInt8] {
        let bits = UInt32(bitPattern: value)
        return [UInt8(bits >> 24), UInt8(bits >> 16 & 0xff), UInt8(bits >> 8 & 0xff), UInt8(bits & 0xff)]
    }

    private static func readBigEndian(_ bytes: [UInt8], at offset: Int) -> Int32 {
        var value: UInt32 = 0
        for index in 0..<4 {
            value = value << 8 | UInt32(bytes[offset + index])
        }
        return Int32(bitPattern: value)
    }

    /// The handshake's device JSON: the message-task form parameters minus
    /// the session, plus the screen and user-agent fields.
    private static func deviceJSON() -> String {
        let params = TiebaClient.shared.params
        let device = params.deviceIdentity
        var pairs = params.form(.proto).filter {
            !["BDUSS", "stoken", "tbs"].contains($0.0)
        }
        let osVersion = pairs.first { $0.0 == "os_version" }?.1 ?? ""
        let netType = pairs.first { $0.0 == "net_type" }?.1 ?? "1"
        pairs.append(("_os_version", osVersion))
        pairs.append(("user_agent", params.userAgent(.proto)))
        pairs.append(("net", netType))
        pairs.append(("_phone_screen", "\(device.screenWidth),\(device.screenHeight)"))
        pairs.append(("scr_w", String(device.screenWidth)))
        pairs.append(("scr_h", String(device.screenHeight)))
        pairs.append(("scr_dip", String(device.screenDensity)))
        pairs.append(("q_type", "0"))
        pairs.append(("pversion", "1.0.3"))
        pairs.append(("_msg_status", "0"))
        pairs.append(("_pic_quality", "0"))
        var seen: Set<String> = []
        var object: [String: String] = [:]
        var order: [String] = []
        for (key, value) in pairs {
            if seen.insert(key).inserted { order.append(key) }
            object[key] = value
        }
        let body = order.map { key in
            "\"\(key)\":\"\(object[key]!.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\""
        }.joined(separator: ",")
        return "{\(body)}"
    }

    private static func parseHandshake(_ payload: [UInt8])
        -> (userId: Int64, available: Int64, groups: [Group], error: PrivateMessageError?)
    {
        var reader = ProtoReader(payload)
        var userId: Int64 = 0
        var available: Int64 = 0
        var groups: [Group] = []
        var error: PrivateMessageError?
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .lengthDelimited):
                error = parseError(reader.readBytes())
            case (2, .lengthDelimited):
                var data = ProtoReader(reader.readBytes())
                while let nested = data.nextTag() {
                    switch (nested.field, nested.wire) {
                    case (1, .lengthDelimited):
                        var group = ProtoReader(data.readBytes())
                        var groupId: Int64 = 0
                        var groupType = 0
                        var lastMsgId: Int64 = 0
                        while let leaf = group.nextTag() {
                            switch (leaf.field, leaf.wire) {
                            case (1, .varint): groupId = Int64(bitPattern: group.readVarint())
                            case (20, .varint): groupType = Int(group.readInt32())
                            case (21, .varint): lastMsgId = Int64(bitPattern: group.readVarint())
                            default: group.skip(leaf.wire)
                            }
                        }
                        groups.append(Group(groupId: groupId, groupType: groupType, lastMsgId: lastMsgId))
                    case (2, .lengthDelimited):
                        var user = ProtoReader(data.readBytes())
                        while let leaf = user.nextTag() {
                            if leaf.field == 1, leaf.wire == .varint {
                                userId = Int64(bitPattern: user.readVarint())
                            } else {
                                user.skip(leaf.wire)
                            }
                        }
                    case (6, .varint):
                        available = Int64(bitPattern: data.readVarint())
                    default:
                        data.skip(nested.wire)
                    }
                }
            default:
                reader.skip(tag.wire)
            }
        }
        return (userId, available, groups, error)
    }

    static func parseError(_ bytes: [UInt8]) -> PrivateMessageError? {
        var reader = ProtoReader(bytes)
        var code = 0
        var message = ""
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .varint): code = Int(reader.readInt32())
            case (2, .lengthDelimited): message = reader.readString()
            default: reader.skip(tag.wire)
            }
        }
        return code == 0 ? nil : .server(code, message)
    }
}

// MARK: - Store and sync

/// The local copy is the record: messages only accumulate, the cursor
/// persists per batch, and unread counts are computed locally. Watching
/// (the messages tab or a conversation on screen) keeps the connection
/// up with backoff; the last watcher leaving closes it after a grace.
@MainActor
final class PrivateMessageStore: ObservableObject {
    static let shared = PrivateMessageStore()

    enum SyncState: Equatable {
        case idle
        case connecting
        case live
        case failed(String)
    }

    @Published private(set) var state: SyncState = .idle
    /// Server notice counts from the counts group: replyme/atme/zan/fans.
    @Published private(set) var liveCounts: [String: Int] = [:]
    @Published private var version = 0

    private struct Persisted: Codable {
        var messages: [PrivateMessageItem] = []
        var chats: [PrivateChat] = []
        var outbox: [PrivateOutboxItem] = []
        var cursors: [String: Int64] = [:]
    }

    private var data = Persisted()
    private var owner: Int64 = 0
    private let connection = ImConnection()
    private var watchers = 0
    private var followTask: Task<Void, Never>?
    private var privateGroupId: Int64 = 0
    private var countsGroupId: Int64 = 0
    private var failures = 0
    private var lastFailure: Date?

    private init() {
        load()
        // A send interrupted by the app dying reads as failed, not sending.
        for index in data.outbox.indices where !data.outbox[index].failed {
            data.outbox[index].failed = true
        }
    }

    // MARK: Persistence

    private var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("private-messages.json")
    }

    private func load() {
        guard let raw = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(Persisted.self, from: raw) else { return }
        data = decoded
    }

    private func persist() {
        version += 1
        if let raw = try? JSONEncoder().encode(data) {
            try? FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try? raw.write(to: fileURL, options: .atomic)
        }
    }

    // MARK: Queries

    struct ChatRow: Identifiable {
        var chat: PrivateChat
        var last: PrivateMessageItem?
        var unread: Int
        var id: Int64 { chat.peerId }
    }

    func chatRows() -> [ChatRow] {
        _ = version
        return data.chats.compactMap { chat in
            let mine = data.messages.filter { $0.peerId == chat.peerId }
            guard let last = mine.max(by: { $0.id < $1.id }) else { return nil }
            let unread = mine.filter {
                !$0.fromMe && ($0.type == 1 || $0.type == 2) && $0.id > chat.readUpTo
            }.count
            return ChatRow(chat: chat, last: last, unread: unread)
        }.sorted { ($0.last?.id ?? 0) > ($1.last?.id ?? 0) }
    }

    var hasUnread: Bool { chatRows().contains { $0.unread > 0 } }

    func messages(peerId: Int64) -> [PrivateMessageItem] {
        _ = version
        return data.messages.filter { $0.peerId == peerId }.sorted { $0.id < $1.id }
    }

    func outbox(peerId: Int64) -> [PrivateOutboxItem] {
        _ = version
        return data.outbox.filter { $0.peerId == peerId }.sorted { $0.recordId < $1.recordId }
    }

    func chat(peerId: Int64) -> PrivateChat? {
        _ = version
        return data.chats.first { $0.peerId == peerId }
    }

    func deleteChat(peerId: Int64) {
        let maxId = data.messages.filter { $0.peerId == peerId }.map(\.id).max() ?? 0
        if let index = data.chats.firstIndex(where: { $0.peerId == peerId }) {
            data.chats[index].deletedUpTo = max(data.chats[index].deletedUpTo, maxId)
        }
        data.messages.removeAll { $0.peerId == peerId }
        data.outbox.removeAll { $0.peerId == peerId }
        persist()
    }

    /// Clears messages and cursors, keeping read/deleted positions, so the
    /// next pull refills history without resurrecting deleted chats.
    func clearAll() {
        data.messages = []
        data.outbox = []
        data.cursors = [:]
        persist()
    }

    // MARK: Watching

    func startWatching() {
        watchers += 1
        guard followTask == nil else { return }
        followTask = Task { [weak self] in await self?.followLoop() }
    }

    func stopWatching() {
        watchers = max(0, watchers - 1)
        guard watchers == 0 else { return }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard let self, self.watchers == 0 else { return }
            self.followTask?.cancel()
            self.followTask = nil
            self.connection.close()
            self.state = .idle
        }
    }

    private func followLoop() async {
        let delays: [UInt64] = [3, 10, 30, 60]
        while !Task.isCancelled {
            guard let session = SessionStore.shared.session, session.uidValue != 0 else {
                state = .idle
                return
            }
            owner = session.uidValue
            state = .connecting
            let started = Date()
            do {
                // No hard failure cap: the catch below refreshes
                // lastFailure on every throw, so a "3 failures within
                // 300s" gate re-arms itself forever and private
                // messages never reconnect until the app restarts.
                // The capped backoff below is the rate limit.
                try await connection.connect()
                guard connection.userId == owner else {
                    connection.close()
                    throw PrivateMessageError.connection("私信账号与当前登录不一致")
                }
                privateGroupId = connection.groups.first { $0.groupType == 6 }?.groupId ?? 0
                countsGroupId = connection.groups.first { $0.groupType == 8 }?.groupId ?? 0
                connection.onPush = { [weak self] groupId in
                    Task { @MainActor in
                        guard let self else { return }
                        if groupId == self.privateGroupId {
                            try? await self.catchUp()
                        } else if groupId == self.countsGroupId {
                            await self.pullCounts()
                        }
                    }
                }
                try await catchUp()
                await pullCounts()
                state = .live
                // Park until the socket drops; onDisconnect resumes us by
                // cancelling nothing — poll the connection instead.
                while !Task.isCancelled, connection.isConnected {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
                if Task.isCancelled { return }
                throw PrivateMessageError.connection("私信连接已断开")
            } catch {
                if Task.isCancelled { return }
                let lived = Date().timeIntervalSince(started)
                if lived >= 30 {
                    failures = 0
                } else {
                    failures += 1
                    lastFailure = Date()
                }
                state = .failed(error.localizedDescription)
                connection.close()
                let delay = delays[min(failures, delays.count - 1)]
                try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
            }
        }
    }

    // MARK: Pulling

    private struct Incoming {
        var id: Int64
        var type: Int
        var senderId: Int64
        var content: String
        var time: Int64
        var senderName: String
        var senderNameShow: String
        var senderPortrait: String
        var toUid: Int64
        var toName: String
        var toNameShow: String
        var toPortrait: String
    }

    private func pull(groupId: Int64, afterId: Int64) async throws -> [Incoming] {
        var group = ProtoWriter()
        group.int64(1, groupId)
        group.int64(2, afterId)
        var dataWriter = ProtoWriter()
        dataWriter.message(6, group.data)
        dataWriter.string(7, "1")
        var request = ProtoWriter()
        request.string(1, "\(TiebaClient.shared.params.deviceIdentity.cuid)|com.baidu.tieba22.10.1.0")
        request.message(2, dataWriter.data)
        let payload = try await connection.request(cmd: 202003, payload: request.data)
        return Self.parseGroupMessages(payload, groupId: groupId)
    }

    func catchUp() async throws {
        guard privateGroupId != 0 else { return }
        let cursorKey = "\(owner)/\(privateGroupId)"
        let firstPull = data.cursors[cursorKey] == nil
        var after = data.cursors[cursorKey] ?? 1
        for _ in 0..<50 {
            let batch = try await pull(groupId: privateGroupId, afterId: after)
            guard let maxId = batch.map(\.id).max(), maxId > after else { break }
            apply(batch, firstPull: firstPull)
            after = maxId
            data.cursors[cursorKey] = after
            persist()
            if batch.isEmpty { break }
        }
    }

    private func apply(_ batch: [Incoming], firstPull: Bool) {
        let freshAfter = Int64(Date().timeIntervalSince1970) - 7 * 24 * 3600
        for message in batch {
            if message.type == 22 {
                // The peer read up to readMsgId; only ever moves forward.
                if message.senderId != owner,
                   let readId = Self.readReceiptId(message.content),
                   let index = data.chats.firstIndex(where: { $0.peerId == message.senderId }) {
                    data.chats[index].peerReadUpTo = max(data.chats[index].peerReadUpTo, readId)
                }
                continue
            }
            guard [1, 2, 30].contains(message.type) else { continue }
            let fromMe = message.senderId == owner
            let peerId = fromMe ? message.toUid : message.senderId
            guard peerId != 0 else { continue }
            let chatIndex = ensureChat(peerId: peerId)
            if message.id <= data.chats[chatIndex].deletedUpTo { continue }
            // The newest message naming the peer names the conversation.
            let peerName = fromMe ? message.toName : message.senderName
            if !peerName.isEmpty {
                data.chats[chatIndex].name = peerName
                data.chats[chatIndex].nameShow = fromMe ? message.toNameShow : message.senderNameShow
                data.chats[chatIndex].portrait = fromMe ? message.toPortrait : message.senderPortrait
            }
            guard !data.messages.contains(where: { $0.id == message.id }) else { continue }
            var item = PrivateMessageItem(
                id: message.id, peerId: peerId, fromMe: fromMe,
                type: message.type, text: message.content, picture: nil,
                time: message.time
            )
            if message.type == 2 {
                guard let picture = Self.parsePicture(message.content) else { continue }
                item.text = ""
                item.picture = picture.url
                item.pictureWidth = picture.width
                item.pictureHeight = picture.height
            }
            data.messages.append(item)
            if firstPull, !fromMe, message.time < freshAfter {
                data.chats[chatIndex].readUpTo = max(data.chats[chatIndex].readUpTo, message.id)
            }
        }
    }

    private func ensureChat(peerId: Int64) -> Int {
        if let index = data.chats.firstIndex(where: { $0.peerId == peerId }) {
            return index
        }
        data.chats.append(PrivateChat(peerId: peerId))
        return data.chats.count - 1
    }

    private func pullCounts() async {
        guard countsGroupId != 0,
              let batch = try? await pull(groupId: countsGroupId, afterId: 0),
              let last = batch.last(where: { $0.type == 10 }),
              let object = try? JSONSerialization.jsonObject(with: Data(last.content.utf8)) as? [String: Any]
        else { return }
        var counts: [String: Int] = [:]
        for key in ["replyme", "atme", "zan", "fans"] {
            counts[key] = (object[key] as? NSNumber)?.intValue ?? 0
        }
        liveCounts = counts
    }

    // MARK: Sending and reading

    func send(peerId: Int64, text: String) async {
        let maxMessageId = data.messages.filter { $0.peerId == peerId }.map(\.id).max() ?? 0
        let maxRecordId = data.outbox.filter { $0.peerId == peerId }.map(\.recordId).max() ?? 0
        let recordId = max(maxMessageId * 100, maxRecordId) + 1
        let item = PrivateOutboxItem(
            recordId: recordId, peerId: peerId, text: text,
            time: Int64(Date().timeIntervalSince1970)
        )
        data.outbox.append(item)
        persist()
        await deliver(item)
    }

    func resend(recordId: Int64) async {
        guard let index = data.outbox.firstIndex(where: { $0.recordId == recordId }) else { return }
        data.outbox[index].failed = false
        data.outbox[index].reason = nil
        persist()
        await deliver(data.outbox[index])
    }

    private func deliver(_ item: PrivateOutboxItem) async {
        do {
            if !connection.isConnected {
                // connect() returns immediately while another connect
                // is in flight (socket set, cipher not yet), and the
                // request below then fails with an encryption error.
                // Wait for the in-flight connect to finish instead.
                let deadline = Date().addingTimeInterval(12)
                while !connection.isConnected, Date() < deadline {
                    try await connection.connect()
                    if connection.isConnected { break }
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
                guard connection.isConnected else {
                    throw PrivateMessageError.connection("私信连接超时")
                }
                privateGroupId = connection.groups.first { $0.groupType == 6 }?.groupId ?? privateGroupId
                countsGroupId = connection.groups.first { $0.groupType == 8 }?.groupId ?? countsGroupId
            }
            var dataWriter = ProtoWriter()
            dataWriter.int64(2, item.peerId)
            dataWriter.int32(3, 1)
            dataWriter.string(4, item.text)
            dataWriter.int64(6, item.recordId)
            var request = ProtoWriter()
            request.message(1, dataWriter.data)
            let payload = try await connection.request(cmd: 205001, payload: request.data)
            let result = Self.parseSendResult(payload)
            if let error = result.error { throw error }
            if result.blockErrno != 0 {
                throw PrivateMessageError.server(result.blockErrno, result.blockMessage)
            }
            guard result.msgId != 0 else {
                throw PrivateMessageError.connection("私信发送失败")
            }
            data.outbox.removeAll { $0.recordId == item.recordId }
            if !data.messages.contains(where: { $0.id == result.msgId }) {
                data.messages.append(PrivateMessageItem(
                    id: result.msgId, peerId: item.peerId, fromMe: true,
                    type: 1, text: item.text, picture: nil, time: item.time
                ))
            }
            _ = ensureChat(peerId: item.peerId)
            persist()
        } catch {
            if let index = data.outbox.firstIndex(where: { $0.recordId == item.recordId }) {
                data.outbox[index].failed = true
                data.outbox[index].reason = error.localizedDescription
            }
            persist()
        }
    }

    func markRead(peerId: Int64) async {
        let mine = data.messages.filter { $0.peerId == peerId }
        guard let maxId = mine.map(\.id).max(),
              let index = data.chats.firstIndex(where: { $0.peerId == peerId }) else { return }
        data.chats[index].readUpTo = max(data.chats[index].readUpTo, maxId)
        persist()
        let peerLatest = mine.filter { !$0.fromMe }.map(\.id).max() ?? 0
        guard peerLatest > data.chats[index].reportedUpTo, privateGroupId != 0,
              connection.isConnected else { return }
        var dataWriter = ProtoWriter()
        dataWriter.int64(1, privateGroupId)
        dataWriter.int64(2, peerId)
        dataWriter.int32(3, 22)
        dataWriter.int64(4, peerLatest)
        var request = ProtoWriter()
        request.message(1, dataWriter.data)
        if let payload = try? await connection.request(cmd: 205006, payload: request.data),
           Self.responseError(payload) == nil,
           let updated = data.chats.firstIndex(where: { $0.peerId == peerId }) {
            data.chats[updated].reportedUpTo = peerLatest
            persist()
        }
    }

    // MARK: Parsing

    private static func responseError(_ payload: [UInt8]) -> PrivateMessageError? {
        var reader = ProtoReader(payload)
        while let tag = reader.nextTag() {
            if tag.field == 1, tag.wire == .lengthDelimited {
                return ImConnection.parseError(reader.readBytes())
            }
            reader.skip(tag.wire)
        }
        return nil
    }

    private static func parseSendResult(_ payload: [UInt8])
        -> (msgId: Int64, blockErrno: Int, blockMessage: String, error: PrivateMessageError?)
    {
        var reader = ProtoReader(payload)
        var msgId: Int64 = 0
        var blockErrno = 0
        var blockMessage = ""
        var error: PrivateMessageError?
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .lengthDelimited):
                error = ImConnection.parseError(reader.readBytes())
            case (2, .lengthDelimited):
                var data = ProtoReader(reader.readBytes())
                while let nested = data.nextTag() {
                    switch (nested.field, nested.wire) {
                    case (1, .varint): msgId = Int64(bitPattern: data.readVarint())
                    case (6, .lengthDelimited):
                        var block = ProtoReader(data.readBytes())
                        while let leaf = block.nextTag() {
                            switch (leaf.field, leaf.wire) {
                            case (1, .varint): blockErrno = Int(block.readInt32())
                            case (2, .lengthDelimited): blockMessage = block.readString()
                            default: block.skip(leaf.wire)
                            }
                        }
                    default: data.skip(nested.wire)
                    }
                }
            default: reader.skip(tag.wire)
            }
        }
        return (msgId, blockErrno, blockMessage, error)
    }

    private static func readReceiptId(_ content: String) -> Int64? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any],
              let params = object["eventParam"] as? [String: Any],
              let value = params["readMsgId"] as? NSNumber else { return nil }
        return value.int64Value
    }

    private static func parsePicture(_ content: String) -> (url: String, width: Int, height: Int)? {
        guard let parsed = try? JSONSerialization.jsonObject(with: Data(content.utf8)) else { return nil }
        let entry: [String: Any]?
        if let array = parsed as? [[String: Any]] {
            entry = array.first
        } else {
            entry = parsed as? [String: Any]
        }
        guard let entry else { return nil }
        let big = entry["big_src"] as? String ?? ""
        let small = entry["src"] as? String ?? ""
        let url = big.isEmpty ? small : big
        guard !url.isEmpty else { return nil }
        let size = (entry["bsize"] as? String ?? "").split(separator: ",")
        let width = size.count > 0 ? Int(size[0]) ?? 0 : 0
        let height = size.count > 1 ? Int(size[1]) ?? 0 : 0
        return (url, width, height)
    }

    private static func parseGroupMessages(_ payload: [UInt8], groupId: Int64) -> [Incoming] {
        var reader = ProtoReader(payload)
        var result: [Incoming] = []
        while let tag = reader.nextTag() {
            guard tag.field == 2, tag.wire == .lengthDelimited else {
                reader.skip(tag.wire)
                continue
            }
            var data = ProtoReader(reader.readBytes())
            while let nested = data.nextTag() {
                guard nested.field == 1, nested.wire == .lengthDelimited else {
                    data.skip(nested.wire)
                    continue
                }
                var group = ProtoReader(data.readBytes())
                var thisGroupId: Int64 = 0
                var messages: [Incoming] = []
                while let leaf = group.nextTag() {
                    switch (leaf.field, leaf.wire) {
                    case (1, .lengthDelimited):
                        var info = ProtoReader(group.readBytes())
                        while let field = info.nextTag() {
                            if field.field == 1, field.wire == .varint {
                                thisGroupId = Int64(bitPattern: info.readVarint())
                            } else {
                                info.skip(field.wire)
                            }
                        }
                    case (2, .lengthDelimited):
                        messages.append(parseMessage(group.readBytes()))
                    default:
                        group.skip(leaf.wire)
                    }
                }
                if thisGroupId == groupId { result.append(contentsOf: messages) }
            }
        }
        return result
    }

    private static func parseMessage(_ bytes: [UInt8]) -> Incoming {
        var reader = ProtoReader(bytes)
        var message = Incoming(
            id: 0, type: 0, senderId: 0, content: "", time: 0,
            senderName: "", senderNameShow: "", senderPortrait: "",
            toUid: 0, toName: "", toNameShow: "", toPortrait: ""
        )
        var senderInfoId: Int64 = 0
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .varint): message.id = Int64(bitPattern: reader.readVarint())
            case (3, .varint): message.type = Int(reader.readInt32())
            case (4, .varint): message.senderId = Int64(bitPattern: reader.readVarint())
            case (5, .lengthDelimited): message.content = reader.readString()
            case (8, .varint): message.time = Int64(reader.readInt32())
            case (10, .lengthDelimited):
                let user = parseUser(reader.readBytes())
                senderInfoId = user.id
                message.senderName = user.name
                message.senderNameShow = user.nameShow
                message.senderPortrait = user.portrait
            case (11, .varint): message.toUid = Int64(bitPattern: reader.readVarint())
            case (12, .lengthDelimited):
                let user = parseUser(reader.readBytes())
                message.toName = user.name
                message.toNameShow = user.nameShow
                message.toPortrait = user.portrait
            default: reader.skip(tag.wire)
            }
        }
        if message.senderId == 0 { message.senderId = senderInfoId }
        return message
    }

    private static func parseUser(_ bytes: [UInt8])
        -> (id: Int64, name: String, nameShow: String, portrait: String)
    {
        var reader = ProtoReader(bytes)
        var id: Int64 = 0
        var name = ""
        var nameShow = ""
        var portrait = ""
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .varint): id = Int64(bitPattern: reader.readVarint())
            case (2, .lengthDelimited): name = reader.readString()
            case (4, .lengthDelimited): portrait = reader.readString()
            case (18, .lengthDelimited): nameShow = reader.readString()
            default: reader.skip(tag.wire)
            }
        }
        return (id, name, nameShow, portrait)
    }
}
