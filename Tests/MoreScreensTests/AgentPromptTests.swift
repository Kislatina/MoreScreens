import Foundation
import Testing

@testable import MoreScreens

@Test func promptSurvivesUnusualPaths() throws {
    let app = URL(fileURLWithPath: "/Applications/Vlad's Apps/MoreScreens.app")
    let prompt = try AgentPrompt.text(app: app, display: 3)
    let path = "/Applications/Vlad's Apps/MoreScreens.app/Contents/Helpers/morescreens-mcp"
    let quoted = "'/Applications/Vlad'\\''s Apps/MoreScreens.app/Contents/Helpers/morescreens-mcp'"
    #expect(prompt.contains("Command: \(path)\n"))
    #expect(prompt.contains("codex mcp add morescreens-main -- \(quoted)\n"))
    #expect(prompt.contains("claude mcp add --scope user morescreens-main -- \(quoted)\n"))
    #expect(prompt.contains("Pass \"display\": 3 in every call."))

    let start = try #require(prompt.range(of: "\n{\n")).lowerBound
    let end = try #require(prompt.range(of: "\n}\n")).upperBound
    let json = try JSONSerialization.jsonObject(with: Data(prompt[start..<end].utf8)) as? [String: Any]
    let servers = try #require(json?["mcpServers"] as? [String: [String: String]])
    #expect(servers == ["morescreens-main": ["command": path]])
}

@Test func statusCheckInPromptIsValidShell() throws {
    let prompt = try AgentPrompt.text(app: URL(fileURLWithPath: "/Applications/MoreScreens.app"), display: 2)
    let line = try #require(prompt.split(separator: "\n").first { $0.hasPrefix("printf ") })
    let command = try #require(line.components(separatedBy: " | ").first)
    let shell = Process()
    let output = Pipe()
    shell.executableURL = URL(fileURLWithPath: "/bin/sh")
    shell.arguments = ["-c", command]
    shell.standardOutput = output
    try shell.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    shell.waitUntilExit()
    let requests = try String(decoding: data, as: UTF8.self).split(separator: "\n").map {
        try #require(try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
    }
    #expect(requests.map { $0["method"] as? String } == ["initialize", "tools/call"])
    let call = try #require(requests.last?["params"] as? [String: Any])
    #expect(call["name"] as? String == "mac_status")
    #expect(call["arguments"] as? [String: Int] == ["display": 2])
}

@Test func promptNeedsAPermanentLocation() {
    for path in [
        "/Volumes/MoreScreens/MoreScreens.app",
        "/private/var/folders/x/T/AppTranslocation/1234/d/MoreScreens.app",
    ] {
        #expect(throws: (any Error).self) { try AgentPrompt.text(app: URL(fileURLWithPath: path), display: 1) }
    }
}
