import Foundation

/// Sends requests the way TiebaNetwork, ProfileInterceptor and FormParamsInterceptor do: the
/// profile's headers, one counter for the process's log ids, a random trace id, and a multipart
/// body of form fields plus the encoded message.
final class TiebaClient {
    static let shared = TiebaClient()

    let params: CommonParams
    private let session: URLSession
    private let lock = NSLock()
    private var lastLogId: Int64 = 0

    init(params: CommonParams = CommonParams()) {
        self.params = params
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 60
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: configuration)
    }

    /// One counter for the process: the time of the first request, then one more for each.
    private func nextLogId() -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        if lastLogId == 0 {
            lastLogId = Int64(Date().timeIntervalSince1970 * 1000)
        } else {
            lastLogId += 1
        }
        return lastLogId
    }

    private func traceId() -> String {
        UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
    }

    /// A path joined to the profile's host. A path the server would send is always readable, and
    /// when one somehow is not, the host itself answers with an error instead of crashing here.
    private func url(_ profile: TiebaProfile, _ path: String) -> URL {
        URL(string: path, relativeTo: profile.baseURL) ?? profile.baseURL
    }

    private func request(_ profile: TiebaProfile, path: String, method: String) -> URLRequest {
        var request = URLRequest(url: url(profile, path))
        request.httpMethod = method
        var seen = Set<String>()
        for (name, value) in params.headers(profile) where !seen.contains(name.lowercased()) {
            request.setValue(value, forHTTPHeaderField: name)
            seen.insert(name.lowercased())
        }
        // The per-request headers of the app's own stacks; the in-app web pages send neither.
        if profile.stack != .webView {
            request.setValue(String(nextLogId()), forHTTPHeaderField: "client_logid")
            request.setValue(traceId(), forHTTPHeaderField: "X-Bd-Traceid")
        }
        return request
    }

    /// Posts one protobuf request: the fields first, then the encoded message named "data".
    @discardableResult
    func postProtobuf(_ profile: TiebaProfile, path: String, message: [UInt8], fields: [(String, String)] = []) async throws -> [UInt8] {
        do {
            let body = MultipartBody(fields: fields, fileField: "data", file: message)
            var request = self.request(profile, path: path, method: "POST")
            request.setValue(body.contentType, forHTTPHeaderField: "Content-Type")
            request.httpBody = body.encoded()
            let (data, response) = try await session.data(for: request)
            try checkStatus(response)
            let bytes = [UInt8](data)
            try TiebaErrorReader.check(bytes)
            return bytes
        } catch {
            DiagnosticsStore.shared.record(error: error, path: path)
            throw error
        }
    }

    /// Posts one raw multipart body, such as an upload: the fields are signed, the file is not.
    func postMultipart(_ profile: TiebaProfile, path: String, fields: [(String, String)], fileField: String, file: [UInt8], checkJson: Bool = true) async throws -> Data {
        do {
            let signed = FormSignature.signedParams(fields, withSig: false)
            let body = MultipartBody(fields: signed, fileField: fileField, file: file)
            var request = self.request(profile, path: path, method: "POST")
            request.setValue(body.contentType, forHTTPHeaderField: "Content-Type")
            request.httpBody = body.encoded()
            let (data, response) = try await session.data(for: request)
            try checkStatus(response)
            if checkJson { try TiebaErrorReader.checkJson(data) }
            return data
        } catch {
            DiagnosticsStore.shared.record(error: error, path: path)
            throw error
        }
    }

    /// Posts one form request: the business parameters with the common ones, then sign and sig.
    @discardableResult
    func postForm(_ profile: TiebaProfile, path: String, params business: [(String, String)], includeTbs: Bool = false, withSig: Bool = false, omitCommon: Set<String> = [], extraHeaders: [(String, String)] = []) async throws -> Data {
        do {
            let businessNames = Set(business.map { $0.0 })
            let common = params.form(profile, includeTbs: includeTbs)
                .filter { !businessNames.contains($0.0) && !omitCommon.contains($0.0) }
            let signed = FormSignature.signedParams(common + business, withSig: withSig)
            let body = signed
                .map { "\(Self.encode($0.0))=\(Self.encode($0.1))" }
                .joined(separator: "&")
            var request = self.request(profile, path: path, method: "POST")
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            for (name, value) in extraHeaders {
                request.setValue(value, forHTTPHeaderField: name)
            }
            request.httpBody = Data(body.utf8)
            let (data, response) = try await session.data(for: request)
            try checkStatus(response)
            try TiebaErrorReader.checkJson(data)
            return data
        } catch {
            DiagnosticsStore.shared.record(error: error, path: path)
            throw error
        }
    }

    /// Gets a JSON page of the web stack, such as the search page or a ranking.
    func get(_ profile: TiebaProfile, path: String, query: [(String, String)] = [], extraHeaders: [(String, String)] = []) async throws -> Data {
        do {
            let suffix = query.isEmpty ? "" : "?" + query.map { "\(Self.encode($0.0))=\(Self.encode($0.1))" }.joined(separator: "&")
            var request = self.request(profile, path: path + suffix, method: "GET")
            request.httpMethod = "GET"
            for (name, value) in extraHeaders {
                request.setValue(value, forHTTPHeaderField: name)
            }
            let (data, response) = try await session.data(for: request)
            try checkStatus(response)
            return data
        } catch {
            DiagnosticsStore.shared.record(error: error, path: path)
            throw error
        }
    }

    private func checkStatus(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            throw TiebaClientError.badStatus(http.statusCode)
        }
    }

    /// The percent encoding form bodies use: everything but the unreserved characters.
    static func encode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
