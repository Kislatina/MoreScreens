import Testing

@testable import MoreScreens

@MainActor
@Test func firstClickWaitsForElectronWithoutRestartingActivation() async throws {
    var requests: [Int32] = []
    let accessibility = ManualAccessibility { pid in
        requests.append(pid)
        return true
    }
    let deadline = try #require(accessibility.prepare(12))
    #expect(accessibility.prepare(12) == deadline)
    var hits = [(1, "AXScrollArea"), (1, "AXScrollArea"), (2, "AXImage")]
    let hit = try await accessibility.resolve(12) { hits.removeFirst() }
    #expect(hit.element == 2)
    #expect(hits.isEmpty)
    #expect(requests == [12])
    #expect(accessibility.prepare(13) != nil)
    #expect(requests == [12, 13])
}

@MainActor
@Test func nativeControlsAndUnsupportedAppsDoNotWait() async throws {
    var requests = 0
    let accessibility = ManualAccessibility { _ in
        requests += 1
        return false
    }
    for role in ["AXButton", "AXTextField", "AXScrollArea"] {
        var attempts = 0
        let hit = try await accessibility.resolve(12) {
            attempts += 1
            return (1, role)
        }
        #expect(attempts == 1)
        #expect(hit.role == role)
    }
    #expect(requests == 1)
}

@MainActor
@Test func invalidatedClickStopsBeforePerformingAnAction() async {
    struct WindowChanged: Error {}
    let accessibility = ManualAccessibility { _ in true }
    var attempts = 0
    await #expect(throws: WindowChanged.self) {
        try await accessibility.resolve(12) {
            attempts += 1
            if attempts > 1 { throw WindowChanged() }
            return (1, "AXScrollArea")
        }
    }
    #expect(attempts == 2)
}

@MainActor
@Test func cancellingTheViewerTaskDiscardsThePendingClick() async {
    let accessibility = ManualAccessibility { _ in true }
    var attempts = 0
    let click = Task {
        try await accessibility.resolve(12) {
            attempts += 1
            withUnsafeCurrentTask { $0?.cancel() }
            return (1, "AXScrollArea")
        }
    }
    await #expect(throws: CancellationError.self) { try await click.value }
    #expect(attempts == 1)
}
