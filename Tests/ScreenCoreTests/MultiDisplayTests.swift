import CoreGraphics
import Foundation
import Testing

@testable import ScreenCore

private let host = CGRect(x: 0, y: 0, width: 1512, height: 982)

@Test func firstDisplayTouchesOnlyTheTopRightCorner() throws {
    let positions = try DisplayBoundary.placement(for: [1], hosts: [host])
    #expect(positions[1] == CGRect(x: 1512, y: -900, width: 1440, height: 900))
}

@Test func everySubsetHasDistinctCornerPlacement() throws {
    let peers = [
        CGRect(x: -1600, y: -300, width: 1600, height: 1000),
        CGRect(x: 1512, y: 20, width: 1220, height: 760),
        CGRect(x: 1512, y: -900, width: 1220, height: 920),
    ]
    for physical in [[host], [host] + peers] {
        for mask in 1..<(1 << Screen.slots.count) {
            let ids = Screen.slots.filter { (mask & (1 << ($0 - 1))) != 0 }
            let frames = try DisplayBoundary.placement(for: ids.reversed(), hosts: physical)
            #expect(frames.count == ids.count)
            for (id, frame) in frames {
                let others = physical + frames.filter { $0.key != id }.values
                #expect(DisplayBoundary.isExtended(frame, hosts: others))
                #expect(
                    others.contains { other in
                        (frame.maxX == other.minX || frame.minX == other.maxX)
                            && (frame.maxY == other.minY || frame.minY == other.maxY)
                    })
                #expect(
                    others.allSatisfy { other in
                        let x = min(frame.maxX, other.maxX) - max(frame.minX, other.minX)
                        let y = min(frame.maxY, other.maxY) - max(frame.minY, other.minY)
                        return x < 0 || y < 0 || (x == 0 && y == 0)
                    })
            }
        }
    }
}

@Test func placementRejectsMissingHostsAndBadIDs() throws {
    #expect(throws: Failure.self) { try DisplayBoundary.placement(for: [1], hosts: []) }
    for ids in [[1, 1], [0], [9], [-1]] {
        #expect(throws: Failure.self) { try DisplayBoundary.placement(for: ids, hosts: [host]) }
    }
}

@Test func physicalMovementIsPreservedAndWarpsReturnToLastHost() throws {
    let hosts = [host, CGRect(x: -2000, y: -500, width: 2000, height: 1300)]
    let virtual = Array(try DisplayBoundary.placement(for: Array(Screen.slots), hosts: hosts).values)
    var fence = PointerFence()
    let last = CGPoint(x: -800, y: -44)
    for p in [CGPoint(x: 20, y: 100), CGPoint(x: 0, y: 55), CGPoint(x: -1, y: 55), last] {
        let move = fence.route(.motion, at: p, hosts: hosts, virtual: virtual)
        #expect(move.destination == nil && !move.suppress)
    }
    for rect in virtual {
        let inside = CGPoint(x: rect.midX, y: rect.midY)
        for input: PointerFence.Input in [.motion, .sample, .scroll] {
            let result = fence.route(input, at: inside, hosts: hosts, virtual: virtual)
            #expect(result.destination == last)
            #expect(result.suppress == (input == .scroll))
        }
    }
}

@Test func clickAndReleaseAreBothSuppressedEvenAfterReturn() throws {
    let virtual = Array(try DisplayBoundary.placement(for: [1, 2], hosts: [host]).values)
    var fence = PointerFence()
    for button in 0...4 {
        let p = CGPoint(x: 1600, y: -40)
        let down = fence.route(.down(button), at: p, hosts: [host], virtual: virtual)
        let back = try #require(down.destination)
        #expect(down.suppress && host.insetBy(dx: 1, dy: 1).contains(back))
        #expect(fence.route(.drag(button), at: back, hosts: [host], virtual: virtual).suppress)
        #expect(fence.route(.up(button), at: back, hosts: [host], virtual: virtual).suppress)
        #expect(!fence.route(.down(button), at: back, hosts: [host], virtual: virtual).suppress)
        let drag = fence.route(.drag(button), at: p, hosts: [host], virtual: virtual)
        #expect(!drag.suppress && drag.destination == back)
        let up = fence.route(.up(button), at: p, hosts: [host], virtual: virtual)
        #expect(!up.suppress && up.destination == back)
    }
}

@Test func unknownRegionsAndMirroredHostPixelsAreNotIntercepted() {
    var fence = PointerFence()
    for point in [CGPoint(x: -9999, y: -9999), CGPoint(x: 45, y: 30)] {
        let result = fence.route(.down(0), at: point, hosts: [host], virtual: [host])
        #expect(!result.suppress && result.destination == nil)
    }
}

@Test func everyToolCanSelectOnlyOneOfTheManagedDisplays() throws {
    for tool in Tool.all {
        let args: Object =
            [
                "mac_read": ["id": 1], "mac_press": ["x": 4, "y": 2],
                "mac_move": ["id": 2, "x": 3, "y": 4],
                "mac_open": ["app": "sample.app"], "mac_set_text": ["x": 0, "y": 0, "text": "test"],
                "mac_help": ["message": "Help"],
            ][tool.name] ?? [:]
        try tool.validate(args)
        for number in Screen.slots {
            try tool.validate(args.merging(["display": number]) { _, new in new })
        }
        for invalid: Any in [0, -1, 9, true, "2", 1.25] {
            #expect(throws: Failure.self) { try tool.validate(args.merging(["display": invalid]) { _, new in new }) }
        }
    }
}

@Test func sharedMonitorUsesOneCornerAndEightFixedRegions() throws {
    let layout = DisplayLayout.shared
    let ids = Set(Screen.slots.map { layout.monitor(for: $0) })
    #expect(ids == [1])
    let positions = try DisplayBoundary.placement(for: Array(ids), hosts: [host], size: layout.monitorSize)
    let monitor = try #require(positions[1])
    #expect(monitor.maxY == host.minY)
    #expect(monitor.minX == host.maxX)
    #expect(!host.intersects(monitor))
    #expect(monitor.width * monitor.height == CGFloat(Screen.slots.count) * Screen.size.width * Screen.size.height)

    var areas: [CGRect] = []
    for number in [8, 3, 5, 6, 1, 7, 4, 2] {
        let local = try layout.sourceRect(for: number)
        let global = try layout.bounds(for: number, on: monitor)
        #expect(global.size == Screen.size)
        #expect(monitor.contains(global))
        #expect(!areas.contains(where: { $0.intersects(global) }))
        #expect(local == global.offsetBy(dx: -monitor.minX, dy: -monitor.minY))
        areas.append(global)
    }
    #expect(try layout.sourceRect(for: 1).origin == .zero)
    #expect(try layout.sourceRect(for: 8).origin == CGPoint(x: 4320, y: 900))
}

@Test func workspaceCaptureIsLocalToTheMonitorAcrossHostMoves() throws {
    for mode in [DisplayLayout.shared, .separate] {
        for n in Screen.slots {
            let crop = try mode.sourceRect(for: n)
            let physical = CGRect(origin: CGPoint(x: -6800, y: -1024), size: mode.monitorSize)
            let global = try mode.bounds(for: n, on: physical)
            #expect(physical.contains(global))
            #expect(global.offsetBy(dx: -physical.minX, dy: -physical.minY) == crop)
            if mode == .separate {
                #expect(crop == CGRect(origin: .zero, size: Screen.size))
                #expect(mode.monitor(for: n) == n)
            }
        }
        for invalid in [0, 9] {
            #expect(throws: Failure.self) { try mode.sourceRect(for: invalid) }
        }
        #expect(throws: Failure.self) { try mode.bounds(for: 1, on: host) }
    }
}

@Test func pointerFenceCoversUnusedRegionsToo() throws {
    let layout = DisplayLayout.shared
    let positions = try DisplayBoundary.placement(for: [1], hosts: [host], size: layout.monitorSize)
    let monitor = try #require(positions[1])
    var fence = PointerFence()
    let last = CGPoint(x: 546, y: 525)
    _ = fence.route(.motion, at: last, hosts: [host], virtual: [monitor])
    for n in Screen.slots {
        let region = try layout.bounds(for: n, on: monitor)
        let point = CGPoint(x: region.midX, y: region.midY)
        let click = fence.route(.down(0), at: point, hosts: [host], virtual: [monitor])
        #expect(click.destination == last && click.suppress)
        #expect(fence.route(.up(0), at: last, hosts: [host], virtual: [monitor]).suppress)
    }
}
