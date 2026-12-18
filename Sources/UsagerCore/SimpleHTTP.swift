import Foundation

struct HTTPResponse: Sendable {
    let status: Int
    let data: Data
    /// Lowercased header names.
    let headers: [String: String]

    var bodySnippet: String {
        String(data: data.prefix(240), encoding: .utf8) ?? ""
    }
}

enum SimpleHTTP {
    static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    static func request(method: String, url: URL, headers: [String: String], body: Data? = nil) async throws -> HTTPResponse {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.httpBody = body
        for (key, value) in headers {
            req.setValue(value, forHTTPHeaderField: key)
        }
        let data: Data
        let resp: URLResponse
        do {
            (data, resp) = try await session.data(for: req)
        } catch {
            throw ProviderError.network(error.localizedDescription)
        }
        guard let http = resp as? HTTPURLResponse else {
            throw ProviderError.network("non-HTTP response")
        }
        var lowered: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            let k = (key as? String ?? String(describing: key)).lowercased()
            let v = value as? String ?? String(describing: value)
            lowered[k] = v
        }
        return HTTPResponse(status: http.statusCode, data: data, headers: lowered)
    }

    /// Parses a Retry-After delta-seconds value; absent or garbage means "told you nothing".
    static func retryAfter(_ headers: [String: String]) -> TimeInterval? {
        guard let value = headers["retry-after"], let seconds = TimeInterval(value), seconds > 0 else { return nil }
        return min(seconds, 3600)
    }
}
