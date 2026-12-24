import Foundation

/// Network seam; tests substitute canned responses.
protocol HTTPTransport: Sendable {
    func post(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionTransport: HTTPTransport {
    /// Ephemeral session for API calls: avoids caching POST bodies/responses in
    /// memory or on disk and bounds stalled connections with explicit timeouts.
    static let defaultSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config)
    }()

    var session: URLSession = URLSessionTransport.defaultSession

    func post(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw HyperliquidError.invalidResponse
        }
        return (data, http)
    }
}
