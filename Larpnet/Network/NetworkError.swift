import Foundation

/// Mirrors the Android app's `network/NetworkError.kt` sealed class -- every repository/API
/// call surfaces one of these instead of a raw `Error`, so UI code never inspects status codes
/// directly. 401/403 map to `.auth` and are additionally broadcast on `AppContainer`'s
/// force-logout stream (see `FriendicaAPIClient`), same split of responsibility as Android's
/// `AuthInterceptor` + `safeApiCall`.
enum NetworkError: Error, Sendable {
    case network(underlying: String)
    case http(status: Int, body: String?)
    case auth
    /// 403 `insufficient_scope`: the login token lacks an OAuth scope the endpoint needs
    /// (see `ClassicPushStore`). Not a dead session, so no forced logout.
    case insufficientScope
    case parse(underlying: String)
    case notLoggedIn
    case invalidURL
}

/// What people see: screens show errors with `String(describing:)`, which printed the raw case
/// -- for a 503 during a server update, the whole HTML of the "Aktualizacja" page. Server pages
/// (HTML) never reach the screen now; a JSON `error` / `error_description` still does, short.
extension NetworkError: CustomStringConvertible, LocalizedError {
    var description: String {
        switch self {
        case .network:
            return String(localized: "No connection to the server. Check your internet connection and try again.")
        case let .http(status, body):
            if status == 502 || status == 503 || status == 504 {
                return String(localized: "Larpnet is being updated or is briefly unavailable. Try again in a moment.")
            }
            if let message = Self.serverMessage(body) {
                return message
            }
            return status >= 500
                ? String(localized: "Server error (\(status)). Try again later.")
                : String(localized: "The server refused the request (\(status)).")
        case .auth:
            return String(localized: "Your session has ended. Please log in again.")
        case .insufficientScope:
            return String(localized: "Please log out and log in again to allow this.")
        case .parse:
            return String(localized: "Unexpected answer from the server. Try again later.")
        case .notLoggedIn:
            return String(localized: "Please log in again.")
        case .invalidURL:
            return String(localized: "Invalid server address.")
        }
    }

    var errorDescription: String? { description }

    /// The `error_description` / `error` of a JSON error body, if short enough to show.
    static func serverMessage(_ body: String?) -> String? {
        guard let data = body?.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let message = (json["error_description"] as? String) ?? (json["error"] as? String)
        guard let message, !message.isEmpty, message.count <= 300 else { return nil }
        return message
    }
}
