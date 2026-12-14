import CoreGraphics
import Foundation
import Testing
@testable import VoiceNotes

@Test func bubbleSpringRespectsBothEndpointsAndSettlesAfterOneSmallOvershoot() {
    let small = BubblePose(.processing, frame: CGRect(x: -425, y: 14, width: 360, height: 102))
    let large = BubblePose(.library, frame: CGRect(x: -1040, y: 180, width: 790, height: 560))
    #expect(small.interpolated(to: large, fraction: 0) == small)
    #expect(small.interpolated(to: large, fraction: 1) == large)
    var overshot = false
    var reveal: CGFloat = 0
    for step in 0...120 {
        let pose = small.interpolated(to: large, fraction: CGFloat(step) / 120)
        #expect(pose.frame.width >= small.frame.width)
        #expect(pose.frame.width < large.frame.width * 1.015)
        #expect(pose.radius >= large.radius && pose.radius <= small.radius)
        #expect(pose.captionOpacity * pose.libraryOpacity == 0)
        #expect(pose.reveal >= reveal && pose.reveal <= 1)
        reveal = pose.reveal
        if pose.frame.width > large.frame.width { overshot = true }
    }
    #expect(overshot)
    let midway = small.interpolated(to: large, fraction: 0.29)
    // Starting another recording must continue from the current screen-space pose.
    let next = BubblePose(.recording, frame: CGRect(x: -350, y: 14, width: 284, height: 58))
    #expect(midway.interpolated(to: next, fraction: 0) == midway)
    #expect(midway.interpolated(to: next, fraction: 1) == next)
}

@Test func libraryExpandsOnTheBubbleDisplayAndFitsItsVisibleArea() {
    let left = CGRect(x: -1440, y: -250, width: 1440, height: 820)
    let previous = CGRect(x: 400, y: 240, width: 790, height: 560)
    let moved = OverlayPlacement.libraryFrame(previous: previous, in: left)
    #expect(left.contains(moved))
    #expect(moved.midX == left.midX && moved.midY == left.midY)
    let custom = moved.offsetBy(dx: 94, dy: 80)
    #expect(OverlayPlacement.libraryFrame(previous: custom, in: left) == custom)
    let compact = CGRect(x: 0, y: 0, width: 710, height: 480)
    #expect(compact.contains(OverlayPlacement.libraryFrame(previous: previous, in: compact)))
}

@Test func globeProjectsAStableRotatingCloudWithBrighterLargerForegroundParticles() {
    func snapshot(at time: Double) -> [PointCloud.Dot] {
        var dots: [PointCloud.Dot] = []
        PointCloud.project(time: time) { dots.append($0) }
        return dots
    }
    let first = snapshot(at: 0)
    let next = snapshot(at: 0.35)
    let repeatFrame = snapshot(at: 0)
    #expect(first.count > 400 && first.count == next.count)
    #expect(first.map(\.x) == repeatFrame.map(\.x))
    #expect(first.map(\.y) != next.map(\.y))
    #expect(first.allSatisfy { (0...1).contains($0.intensity) && hypot($0.x, $0.y) < 1.2 })
    let near = first.filter { $0.depth > 0.75 }
    let far = first.filter { $0.depth < 0.25 }
    #expect(!near.isEmpty && !far.isEmpty)
    func mean(_ dots: [PointCloud.Dot], _ key: KeyPath<PointCloud.Dot, Double>) -> Double {
        dots.reduce(0.0) { $0 + $1[keyPath: key] } / Double(dots.count)
    }
    #expect(mean(near, \.intensity) > 2 * mean(far, \.intensity))
    #expect(mean(near, \.diameter) > 1.5 * mean(far, \.diameter))
}

@MainActor
@Test func aCompletedNoteClearsFiltersAndRestartsTheReveal() throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "Notes.json")
    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    let library = NoteLibrary(file: file)
    let note = SavedNote.blank()
    try library.add(note)
    let selection = LibrarySelection(library: library)
    selection.query = "hidden"
    let last = selection.arrival
    selection.showCompletedNote(note.id)
    #expect(selection.query.isEmpty && selection.id == note.id)
    #expect(last != selection.arrival)
}
