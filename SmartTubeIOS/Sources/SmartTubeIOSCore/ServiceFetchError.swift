import Foundation

// MARK: - ServiceFetchError

/// Errors thrown by community-data service fetchers (SponsorBlock, DeArrow,
/// RYD). Distinguishes transport/HTTP/decoding failures from a successful
/// empty response so callers never cache a failure as "no data".
public enum ServiceFetchError: Error, LocalizedError, Sendable, Equatable {
    case invalidURL
    case httpStatus(Int)
    case unsupportedResponse
    case decoding(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "Invalid service URL"
        case .httpStatus(let code): return "Server returned HTTP \(code)"
        case .unsupportedResponse: return "Unsupported server response"
        case .decoding(let message): return "Invalid response data: \(message)"
        }
    }
}
