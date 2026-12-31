import Foundation

/// Live mids for every perp DEX over Hyperliquid's WebSocket `allMids` subscription.
/// Builder-DEX keys carry their DEX ("xyz:NVDA"), so they never clash with core.
/// App-only: the widget extension polls and never compiles this.
///
/// The stream keeps just the newest raw payload and only decodes when the
/// consumer asks for the next update, avoiding wasted JSON parsing while the
/// consumer throttles repaints. It reconnects with backoff until cancelled.
enum MidsFeed {
    private static let pingInterval: Duration = .seconds(50)
    private static let maxBackoff: Duration = .seconds(30)
    private static let decoder = JSONDecoder()
    private static let allMidsMarker = Data(#""allMids""#.utf8)

    private struct Envelope: Decodable {
        struct Payload: Decodable { let mids: [String: String] }
        let channel: String
        let data: Payload?

        enum CodingKeys: String, CodingKey { case channel, data }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            channel = try c.decode(String.self, forKey: .channel)
            data = channel == "allMids" ? try? c.decode(Payload.self, forKey: .data) : nil
        }
    }

    static func stream(network: HyperliquidNetwork) -> AsyncStream<[String: Double]> {
        var producerTask: Task<Void, Never>?
        let raw = AsyncStream<Data>(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task {
                var backoff: Duration = .seconds(1)
                while !Task.isCancelled {
                    let delivered = await connect(to: network.webSocketURL) { continuation.yield($0) }
                    if delivered { backoff = .seconds(1) }
                    try? await Task.sleep(for: backoff)
                    backoff = min(backoff * 2, maxBackoff)
                }
                continuation.finish()
            }
            producerTask = task
            continuation.onTermination = { _ in task.cancel() }
        }

        var iterator = raw.makeAsyncIterator()
        let taskToCancel = producerTask
        return AsyncStream(unfolding: {
            while !Task.isCancelled, let payload = await iterator.next() {
                if let mids = decodeMids(payload) { return mids }
            }
            return nil
        }, onCancel: {
            taskToCancel?.cancel()
        })
    }

    /// Mids from one `allMids` message; nil for any other channel or shape
    /// (`pong`, `subscriptionResponse`, ...).
    static func decodeMids(_ message: Data) -> [String: Double]? {
        guard let envelope = try? decoder.decode(Envelope.self, from: message),
              envelope.channel == "allMids",
              let mids = envelope.data?.mids else { return nil }
        return mids.mapValues { $0.hlDouble }
    }

    /// One connection's lifetime: subscribe, keep alive, deliver raw `allMids`
    /// payloads until the socket fails or the task is cancelled. Returns
    /// whether any mids arrived, so a connection that worked resets the
    /// reconnect backoff.
    private static func connect(
        to url: URL, onPayload: (Data) -> Void
    ) async -> Bool {
        let socket = URLSessionTransport.defaultSession.webSocketTask(with: url)
        socket.resume()

        return await withTaskCancellationHandler {
            defer { socket.cancel(with: .goingAway, reason: nil) }

            let ping = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: pingInterval)
                    try? await socket.send(.string(#"{"method":"ping"}"#))
                }
            }
            defer { ping.cancel() }

            var delivered = false
            do {
                try await socket.send(.string(#"{"method":"subscribe","subscription":{"type":"allMids","dex":"ALL_DEXS"}}"#))
                while !Task.isCancelled {
                    let message = try await socket.receive()
                    let payload: Data
                    switch message {
                    case .string(let text): payload = Data(text.utf8)
                    case .data(let data): payload = data
                    @unknown default: continue
                    }
                    // Skip non-mids frames (e.g. pong) without overwriting the
                    // newest buffered mids payload or invoking JSONDecoder.
                    if payload.range(of: allMidsMarker) != nil {
                        delivered = true
                        onPayload(payload)
                    }
                }
            } catch {}
            return delivered
        } onCancel: {
            socket.cancel(with: .goingAway, reason: nil)
        }
    }
}
