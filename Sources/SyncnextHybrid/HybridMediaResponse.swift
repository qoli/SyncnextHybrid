import CryptoKit
import Foundation

/// HTTP evidence from an existing media transfer. Observing this never opens a
/// connection. Source/resource identifiers are hashes, not replayable URLs.
public struct HybridMediaResponse: Sendable, Equatable {
    public let sourceID: String
    public let resourceID: String
    public let status: Int

    public static func sourceID(for url: URL) -> String {
        SHA256.hash(data: Data(url.absoluteString.utf8))
            .map { String(format: "%02x", $0) }.joined()
    }

    init?(diagnosticLine: String) {
        guard let transfer = HybridMediaTransfer(diagnosticLine: diagnosticLine) else { return nil }
        self.init(transfer)
    }

    init?(_ transfer: HybridMediaTransfer) {
        guard case .http(let status) = transfer.result else { return nil }
        sourceID = transfer.sourceID
        resourceID = transfer.resourceID
        self.status = status
    }
}

public struct HybridMediaTransfer: Sendable, Equatable {
    public enum Result: Sendable, Equatable {
        case http(Int)
        case transportError(Int)
    }

    public let sourceID: String
    public let resourceID: String
    public let result: Result
    public let isAVIO: Bool

    /// Adapter for the exact-pinned MediaRequestDiagnostics wire format. Keep
    /// this boundary here instead of making App recovery interpret log prose.
    init?(diagnosticLine: String) {
        let tokens = diagnosticLine.split(separator: " ")
        guard tokens.first == "MEDIA_REQUEST" else { return nil }
        var fields: [Substring: Substring] = [:]
        for token in tokens.dropFirst() {
            let pair = token.split(separator: "=", maxSplits: 1)
            guard pair.count == 2 else { continue }
            fields[pair[0]] = pair[1]
        }
        guard fields["cancelRequested"] != "true",
              let sourceID = fields["sourceID"], let resourceID = fields["resourceID"],
              Self.isSourceID(sourceID), Self.isSourceID(resourceID) else { return nil }
        switch fields["event"] {
        case "response":
            guard let raw = fields["status"], let status = Int(raw),
                  (100...599).contains(status) else { return nil }
            result = .http(status)
        case "finished":
            guard fields["cancelRequested"] == "false", fields["finished"] == "true",
                  let raw = fields["errorCode"], let code = Int(raw),
                  code != 0, code != NSURLErrorCancelled else { return nil }
            result = .transportError(code)
        default:
            return nil
        }
        self.sourceID = String(sourceID)
        self.resourceID = String(resourceID)
        switch fields["transport"] {
        case "avio-held-http1", "avio-range", "avio-stream", "avio-urlsession":
            isAVIO = true
        default:
            isAVIO = false
        }
    }

    private static func isSourceID(_ value: Substring) -> Bool {
        value.count == 64 && value.allSatisfy { "0123456789abcdef".contains($0) }
    }
}
