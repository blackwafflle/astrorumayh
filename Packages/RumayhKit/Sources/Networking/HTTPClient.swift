import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct HTTPResponse: Sendable {
    public var statusCode: Int
    public var body: Data
    public var headers: [String: String]
    public init(statusCode: Int, body: Data, headers: [String: String] = [:]) {
        self.statusCode = statusCode
        self.body = body
        self.headers = headers
    }
}

public enum NetworkError: Error, Equatable, Sendable {
    case offline
    case timedOut
    case http(status: Int, body: String)
    case transport(String)
    case decoding(String)
    case invalidRequest(String)

    public var isConnectivityProblem: Bool {
        switch self {
        case .offline, .timedOut, .transport: return true
        default: return false
        }
    }
}

/// Abstraction over HTTP so providers are testable and replaceable.
public protocol HTTPClient: Sendable {
    func send(_ request: URLRequest) async throws -> HTTPResponse
}

/// URLSession-backed client. HTTPS only; uses an ephemeral session so no responses
/// containing location queries are written to the shared on-disk cache.
public final class URLSessionHTTPClient: HTTPClient, @unchecked Sendable {
    private let session: URLSession
    private let userAgent: String

    public init(userAgent: String, timeout: TimeInterval = 15) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout * 2
        #if !canImport(FoundationNetworking)
        config.waitsForConnectivity = false // read-only (and already false) in swift-corelibs-foundation
        #endif
        config.httpAdditionalHeaders = ["User-Agent": userAgent, "Accept": "application/json"]
        self.session = URLSession(configuration: config)
        self.userAgent = userAgent
    }

    public func send(_ request: URLRequest) async throws -> HTTPResponse {
        guard let url = request.url, url.scheme?.lowercased() == "https" || url.host == "localhost" else {
            throw NetworkError.invalidRequest("Only HTTPS endpoints are allowed")
        }
        var req = request
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        // A continuation over dataTask works on every platform's Foundation (incl. Linux).
        return try await withCheckedThrowingContinuation { cont in
            let task = session.dataTask(with: req) { data, response, error in
                if let error = error as NSError? {
                    switch error.code {
                    case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorDataNotAllowed:
                        cont.resume(throwing: NetworkError.offline)
                    case NSURLErrorTimedOut:
                        cont.resume(throwing: NetworkError.timedOut)
                    default:
                        cont.resume(throwing: NetworkError.transport(error.localizedDescription))
                    }
                    return
                }
                guard let http = response as? HTTPURLResponse else {
                    cont.resume(throwing: NetworkError.transport("No HTTP response"))
                    return
                }
                var headers: [String: String] = [:]
                for (k, v) in http.allHeaderFields { headers[String(describing: k)] = String(describing: v) }
                cont.resume(returning: HTTPResponse(statusCode: http.statusCode, body: data ?? Data(), headers: headers))
            }
            task.resume()
        }
    }
}

public extension HTTPResponse {
    /// Throws `NetworkError.http` for non-2xx responses.
    func validated() throws -> HTTPResponse {
        guard (200..<300).contains(statusCode) else {
            throw NetworkError.http(status: statusCode, body: String(decoding: body.prefix(512), as: UTF8.self))
        }
        return self
    }
}

/// Simple serial rate limiter (e.g. Nominatim's 1 request/second policy).
public actor RateLimiter {
    private let minimumInterval: TimeInterval
    private var last: Date = .distantPast

    public init(minimumInterval: TimeInterval) { self.minimumInterval = minimumInterval }

    public func waitTurn() async {
        let now = Date()
        let wait = last.addingTimeInterval(minimumInterval).timeIntervalSince(now)
        if wait > 0 {
            last = now.addingTimeInterval(wait)
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        } else {
            last = now
        }
    }
}
