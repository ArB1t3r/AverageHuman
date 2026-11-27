import Foundation

/// Deliberately excludes NSError descriptions/userInfo: those can contain private URLs.
public struct ReaderFailure: Sendable {
    public enum Kind: String, Sendable { case contentProcessTerminated, navigationFailed }
    public let kind: Kind
    public let code: Int
    public init(kind: Kind, code: Int = 0) { self.kind = kind; self.code = code }
}
