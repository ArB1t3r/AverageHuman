// averagehuman-mcp: a local Model Context Protocol server for AverageHuman's mail store.
//
// MCP clients (Claude Code, Claude Desktop, and others) launch this binary and talk to it over stdio.
// It reads the same local database as the app and is off until turned on in AverageHuman → Settings → Integrations.
//
//   claude mcp add averagehuman -- /Applications/AverageHuman.app/Contents/MacOS/averagehuman-mcp
//
// Options: --database <path> reads a different store (also AVERAGEHUMAN_DATABASE), for development.
import AppKit
import AverageHumanCore

func databasePath() throws -> String {
    let arguments = CommandLine.arguments
    if let flag = arguments.firstIndex(of: "--database"), arguments.indices.contains(flag + 1) {
        return arguments[flag + 1]
    }
    if let path = ProcessInfo.processInfo.environment["AVERAGEHUMAN_DATABASE"] { return path }
    return try Database.defaultURL().path
}

do {
    // Check permission before touching the mail database or requesting its Keychain key.
    guard MCPSettings.isEnabled() else {
        FileHandle.standardError.write(Data("averagehuman-mcp: Enable the integration in AverageHuman Settings first.\n".utf8))
        exit(1)
    }
    guard !CommandLine.arguments.contains("--audit-verification-codes") else {
        FileHandle.standardError.write(Data("averagehuman-mcp: Mailbox diagnostics are not available.\n".utf8))
        exit(1)
    }
    // The store is encrypted; its key comes from the Keychain. averagehuman-mcp is signed with AverageHuman's identity,
    // so the Keychain hands it over without asking.
    let repo = try MailStore.openForReading(path: try databasePath(), secrets: KeychainStore())
    let server = MCPServer(
        repo: repo,
        isEnabled: { MCPSettings.isEnabled() },
        openURL: { NSWorkspace.shared.open($0) }
    )
    server.run()
} catch {
    // stdout belongs to the protocol, so report problems on stderr.
    FileHandle.standardError.write(Data("averagehuman-mcp: \(error.localizedDescription)\n".utf8))
    exit(1)
}
