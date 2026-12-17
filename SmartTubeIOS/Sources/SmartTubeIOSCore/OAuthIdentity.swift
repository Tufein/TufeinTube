import Foundation

// MARK: - OAuthIdentity
//
// Pure helpers for extracting the numeric Gaia ID from an OIDC id_token.
// The token-exchange response for the TV device-code flow includes an id_token
// whose `sub` claim is the Gaia ID (openid scope). Parsing it locally means a
// new account has a stable identity immediately after token exchange, before
// any background tokeninfo call.

public enum OAuthIdentity {

    /// Extracts the `sub` claim from a JWT id_token, or nil if malformed/absent.
    public static func gaiaId(fromIDToken idToken: String) -> String? {
        let segments = idToken.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count >= 2 else { return nil }
        var payload = String(segments[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while payload.count % 4 != 0 {
            payload.append("=")
        }
        guard let data = Data(base64Encoded: payload),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        if let sub = json["sub"] as? String {
            let trimmed = sub.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let number = json["sub"] as? NSNumber {
            return number.stringValue
        }
        return nil
    }
}
