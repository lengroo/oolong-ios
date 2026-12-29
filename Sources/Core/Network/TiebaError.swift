import Foundation

/// What the server asks the user to complete before it accepts a write: a captcha
/// (error 5 or 6, or need_vcode), as VerificationRequiredException carries it on Android.
struct CaptchaChallenge: Identifiable {
    let vcodeMd5: String
    let vcodeType: String
    let picUrl: String
    /// need_vcode from the info field: the trigger when the error code itself is zero.
    let needVcode: Bool

    var id: String { picUrl }

    /// Whether the challenge opens as a web page in the app: type 6, with its address.
    var inApp: Bool { vcodeType == "6" && picUrl.hasPrefix("http") }

    /// Reads the captcha fields out of an AddPostResponseData body: PostAntiInfo (14)
    /// first, VcodeInfo (17) after it, the way PostRemoteDataSource reads them.
    /// Returns nothing when there is no page to open.
    static func parse(data: [UInt8]) -> CaptchaChallenge? {
        var reader = ProtoReader(data)
        var info: (needVcode: Bool, md5: String, type: String, picUrl: String)?
        var anti: (md5: String, type: String, picUrl: String)?
        while let tag = reader.nextTag() {
            if tag.field == 14, tag.wire == .lengthDelimited {
                info = parseInfo(reader.readBytes())
            } else if tag.field == 17, tag.wire == .lengthDelimited {
                anti = parseVcode(reader.readBytes())
            } else {
                reader.skip(tag.wire)
            }
        }
        let md5 = info?.md5 ?? anti?.md5 ?? ""
        let type = info?.type ?? anti?.type ?? ""
        let picUrl = info?.picUrl ?? anti?.picUrl ?? ""
        guard !picUrl.isEmpty else { return nil }
        return CaptchaChallenge(vcodeMd5: md5, vcodeType: type, picUrl: picUrl, needVcode: info?.needVcode ?? false)
    }

    // PostAntiInfo: need_vcode = 3, vcode_md5 = 4, vcode_type = 6, vcode_pic_url = 12.
    private static func parseInfo(_ bytes: [UInt8]) -> (needVcode: Bool, md5: String, type: String, picUrl: String) {
        var reader = ProtoReader(bytes)
        var needVcode = false
        var md5 = ""
        var type = ""
        var picUrl = ""
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (3, .lengthDelimited): needVcode = reader.readString() == "1"
            case (4, .lengthDelimited): md5 = reader.readString()
            case (6, .lengthDelimited): type = reader.readString()
            case (12, .lengthDelimited): picUrl = reader.readString()
            default: reader.skip(tag.wire)
            }
        }
        return (needVcode, md5, type, picUrl)
    }

    // VcodeInfo: vcode_md5 = 1, vcode_pic_url = 2, vcode_type = 3.
    private static func parseVcode(_ bytes: [UInt8]) -> (md5: String, type: String, picUrl: String) {
        var reader = ProtoReader(bytes)
        var md5 = ""
        var picUrl = ""
        var type = ""
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .lengthDelimited): md5 = reader.readString()
            case (2, .lengthDelimited): picUrl = reader.readString()
            case (3, .lengthDelimited): type = reader.readString()
            default: reader.skip(tag.wire)
            }
        }
        return (md5, type, picUrl)
    }
}

/// A captcha passed: the answer to send with the post again, with the challenge it came from.
struct CaptchaAnswer {
    let vcode: String
    let vcodeMd5: String
    let vcodeType: String
}

/// The server refused a write until the user completes a captcha.
struct CaptchaRequired: LocalizedError {
    let challenge: CaptchaChallenge

    var errorDescription: String? { "需要完成验证才能发送" }
}

/// A protocol error the server reported in a response's error field.
struct TiebaServerError: LocalizedError {
    let code: Int32
    let message: String

    var errorDescription: String? {
        // Always show the code: a bare message like "未知错误" says nothing about
        // why the server refused, and the code is what identifies the reason.
        message.isEmpty ? "贴吧返回了错误 \(code)" : "\(message)（\(code)）"
    }
}

/// What went wrong before the server answered.
enum TiebaClientError: LocalizedError {
    case notLoggedIn
    case sessionExpired
    case badStatus(Int)
    case unreadable(String)

    var errorDescription: String? {
        switch self {
        case .notLoggedIn: return "先登录再操作"
        case .sessionExpired: return "登录已过期，请重新登录"
        case .badStatus(let code): return "服务器返回 HTTP \(code)"
        case .unreadable(let why): return "看不懂服务器的回应：\(why)"
        }
    }
}

enum TiebaErrorReader {
    /// Reads field 1 of a protobuf response as tieba.Error and throws when its code is not zero,
    /// which is what ProtobufConverterFactory does for every response.
    static func check(_ bytes: [UInt8]) throws {
        var reader = ProtoReader(bytes)
        while let tag = reader.nextTag() {
            if tag.field == 1, tag.wire == .lengthDelimited {
                let body = reader.readBytes()
                if let error = parse(body), error.code != 0 {
                    // A captcha (error 5 or 6) carries what the verification page needs in
                    // the data field, so the caller can show it instead of a dead error.
                    if (error.code == 5 || error.code == 6),
                       let challenge = captchaChallenge(in: bytes) {
                        throw CaptchaRequired(challenge: challenge)
                    }
                    throw error
                }
            } else {
                reader.skip(tag.wire)
            }
        }
    }

    /// AddPollPostResponse is unlike other responses: the data is field 1 and the error
    /// is field 2, so the usual field-1 check only sees the data's own error_code.
    /// Check the error field too, and throw whichever is non-zero.
    static func checkVote(_ bytes: [UInt8]) throws {
        var reader = ProtoReader(bytes)
        while let tag = reader.nextTag() {
            if tag.field == 2, tag.wire == .lengthDelimited {
                let body = reader.readBytes()
                if let error = parse(body), error.code != 0 {
                    throw error
                }
            } else {
                reader.skip(tag.wire)
            }
        }
    }

    /// The data field of a response, parsed for its captcha fields — only run when the
    /// error already said captcha, so the common path pays nothing for it.
    private static func captchaChallenge(in bytes: [UInt8]) -> CaptchaChallenge? {
        var reader = ProtoReader(bytes)
        while let tag = reader.nextTag() {
            if tag.field == 2, tag.wire == .lengthDelimited {
                return CaptchaChallenge.parse(data: reader.readBytes())
            }
            reader.skip(tag.wire)
        }
        return nil
    }

    private static func parse(_ bytes: [UInt8]) -> TiebaServerError? {
        var reader = ProtoReader(bytes)
        var code: Int32 = 0
        var message = ""
        while let tag = reader.nextTag() {
            switch tag.field {
            case 1 where tag.wire == .varint: code = reader.readInt32()
            case 2 where tag.wire == .lengthDelimited: message = reader.readString()
            default: reader.skip(tag.wire)
            }
        }
        return TiebaServerError(code: code, message: message)
    }

    /// Checks a form stack's JSON response the way checkJsonResponse does: a non-zero
    /// error_code throws, and a refreshed anti_stat.tbs is kept. A captcha demand
    /// (error 5 or 6, or info.need_vcode == "1") throws CaptchaRequired instead, with
    /// the fields taken from the first of info / anti_stat / anti that has them —
    /// the same order checkJsonResponse reads them in. Without a page to open there
    /// is nothing to show, so that case falls through to the plain server error.
    static func checkJson(_ data: Data) throws {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw TiebaClientError.unreadable("不是 JSON")
        }
        if let antiStat = object["anti_stat"] as? [String: Any],
           let tbs = antiStat["tbs"] as? String, !tbs.isEmpty {
            SessionStore.shared.updateTbs(tbs)
        }
        let code = numberOf(object["error_code"])
        let message = (object["error_msg"] as? String) ?? ""
        let info = object["info"] as? [String: Any]
        let needVcode = stringOf(info?["need_vcode"]) == "1"
        if needVcode || code == 5 || code == 6 {
            if let challenge = captchaChallengeJson(info: info, antiStat: object["anti_stat"] as? [String: Any], anti: object["anti"] as? [String: Any], needVcode: needVcode) {
                throw CaptchaRequired(challenge: challenge)
            }
            throw TiebaServerError(code: Int32(code), message: message.isEmpty ? "需要完成验证才能发送" : message)
        }
        if code != 0 {
            throw TiebaServerError(code: Int32(code), message: message)
        }
    }

    /// The captcha fields of a form response: the first of info / anti_stat / anti
    /// that carries a vcode_md5, as checkJsonResponse does. Nothing when no page
    /// address came with it.
    private static func captchaChallengeJson(info: [String: Any]?, antiStat: [String: Any]?, anti: [String: Any]?, needVcode: Bool) -> CaptchaChallenge? {
        for fields in [info, antiStat, anti] {
            guard let fields, !stringOf(fields["vcode_md5"]).isEmpty else { continue }
            let picUrl = stringOf(fields["vcode_pic_url"])
            guard !picUrl.isEmpty else { continue }
            return CaptchaChallenge(
                vcodeMd5: stringOf(fields["vcode_md5"]),
                vcodeType: stringOf(fields["vcode_type"]),
                picUrl: picUrl,
                needVcode: needVcode
            )
        }
        return nil
    }

    private static func stringOf(_ value: Any?) -> String {
        switch value {
        case let string as String: return string
        case let number as NSNumber: return number.stringValue
        default: return ""
        }
    }

    private static func numberOf(_ value: Any?) -> Int {
        switch value {
        case let string as String: return Int(string) ?? 0
        case let number as NSNumber: return number.intValue
        case let double as Double: return Int(double)
        default: return 0
        }
    }
}

/// The error as the user should read it (upstream userMessage): a lost
/// connection says so, a signed-out server answer says so, the server's own
/// words stand, and anything else is unknown — never a technical message.
extension Error {
    var isNetworkError: Bool {
        if let urlError = self as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .timedOut,
                 .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
                 .internationalRoamingOff, .dataNotAllowed, .callIsActive:
                return true
            default: return false
            }
        }
        return false
    }

    /// Whether only signing in again mends it.
    var isSignedOutError: Bool {
        if let client = self as? TiebaClientError {
            switch client { case .notLoggedIn, .sessionExpired: return true; default: return false }
        }
        if let server = self as? TiebaServerError { return server.message.contains("未登录") }
        return false
    }

    var userMessage: String {
        if isNetworkError { return "无法连接网络" }
        if isSignedOutError { return "还没有登录" }
        if let server = self as? TiebaServerError {
            return server.message.isEmpty ? "未知错误" : server.errorDescription ?? server.message
        }
        if let localized = self as? LocalizedError, let text = localized.errorDescription, !text.isEmpty,
           text.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains(Int($0.value)) }) {
            return text
        }
        return "未知错误"
    }
}
