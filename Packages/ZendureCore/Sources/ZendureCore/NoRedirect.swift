import Foundation

/// Refuse toute redirection : un jeton ou un mot de passe ne part jamais vers un
/// autre hôte que celui demandé.
public final class NoRedirect: NSObject, URLSessionTaskDelegate, Sendable {
    public override init() { super.init() }

    public func urlSession(_ session: URLSession, task: URLSessionTask,
                           willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest) async -> URLRequest? { nil }
}
