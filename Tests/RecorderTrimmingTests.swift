// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AVFoundation

/// Runs the editor's actual trim handles, playhead and seeking against a
/// player whose seeks finish when the test says so.
enum RecorderTrimmingTests {
    /// Stands in for the main queue, so a finished seek is handled at once.
    enum DispatchQueue {
        struct Main { func async(_ work: () -> Void) { work() } }
        static let main = Main()
    }
    final class Item { var forwardPlaybackEndTime = CMTime.invalid }
    final class Player {
        var currentItem: Item? = Item()
        var isPlaying = false
        var time = CMTime.zero
        /// Every seek asked for, and the one still under way.
        var targets: [Double] = []
        private var finish: ((Bool) -> Void)?

        func seek(to target: CMTime, toleranceBefore: CMTime, toleranceAfter: CMTime,
                  completionHandler: @escaping (Bool) -> Void) {
            finish?(false)
            targets.append(target.seconds)
            time = target
            finish = completionHandler
        }
        func finishSeek() {
            let done = finish
            finish = nil
            done?(true)
        }
        func finishAllSeeks() { while finish != nil { finishSeek() } }
        func play() { isPlaying = true }
        func pause() { isPlaying = false }
        func currentTime() -> CMTime { time }
    }
    class State {
        let player = Player()
        let duration = 10.0
        let sourceFrameRate = 10
        var endTolerance: Double { 1.5 / Double(sourceFrameRate) }
        var sourceTime = 0.0
        var isPlaying = false
        var document = RecorderEditDocument(trimEnd: 10)
        var undoStack: [RecorderEditDocument] = []
        var redoStack: [RecorderEditDocument] = []
        var suppressUndo = false
        var interactionSnapshot: RecorderEditDocument?
        var isSeeking = false
        var pendingSeek: CMTime?
        var seekGeneration = 0
        var persistCount = 0
        func persist() { persistCount += 1 }
    }

    private static func near(_ value: Double?, _ expected: Double) -> Bool {
        value.map { abs($0 - expected) < 0.002 } ?? false
    }

    static func run(_ suite: TestSuite) {
        let model = Model()
        model.seek(to: 5)
        model.player.finishAllSeeks()

        model.dragTrim(.start, by: 0)
        suite.expect(model.interactionSnapshot == nil && model.undoStack.isEmpty,
                     "pressing a handle without moving it edits nothing")

        model.dragTrim(.start, by: 1.04)
        suite.expect(near(model.trim.start, 1) && near(model.player.targets.last, 1),
                     "a dragged start lands on a whole frame and shows it")
        suite.expect(model.sourceTime == 5, "the playhead stays where it was while a handle moves")
        for step in 2...4 { model.dragTrim(.start, by: Double(step)) }
        suite.expect(near(model.player.targets.last, 1),
                     "a seek under way is left to finish rather than cancelled by the next movement")
        model.player.finishAllSeeks()
        suite.expect(near(model.player.targets.last, 4) && model.player.targets.count == 3,
                     "the picture then catches up with the latest position only")

        model.dragTrim(.start, by: 7)
        suite.expect(model.sourceTime == 7, "a trim that runs over the playhead pushes it along")
        model.dragTrim(.start, by: 2)
        suite.expect(model.sourceTime == 5, "and gives it back when the handle returns")
        model.player.finishAllSeeks()
        model.finishTrimming()
        model.player.finishAllSeeks()
        suite.expect(near(model.player.targets.last, 5), "letting go shows the playhead's frame again")
        suite.expect(model.undoStack.count == 1 && model.persistCount == 1,
                     "a whole drag is one undo entry and one save")

        model.dragTrim(.end, by: -2)
        model.player.finishAllSeeks()
        suite.expect(near(model.trim.end, 8) && near(model.player.targets.last, 7.9),
                     "a dragged end shows the last frame it keeps")
        suite.expect(!model.player.currentItem!.forwardPlaybackEndTime.isValid,
                     "frames past the old end stay reachable during the drag")
        model.dragTrim(.end, by: -20)
        suite.expect(near(model.trim.start, 2) && near(model.trim.end, 2 + RecorderSupport.minimumTrimSeconds),
                     "one end never pushes the other")
        model.dragTrim(.end, by: -2)
        model.finishTrimming()
        model.player.finishAllSeeks()
        suite.expect(near(model.player.currentItem?.forwardPlaybackEndTime.seconds, 8),
                     "playback stops at the trim")

        // The player's clock leaves out the cuts, the recording's does not.
        model.document.cuts = [.init(start: 3, end: 4)]
        model.seek(to: 6)
        model.player.finishAllSeeks()
        suite.expect(model.sourceTime == 6 && near(model.player.targets.last, 5),
                     "a moment after a cut is found on the player's shorter clock")
        model.seek(to: 100)
        model.player.finishAllSeeks()
        model.play()
        suite.expect(model.sourceTime == model.trim.start && model.isPlaying,
                     "playing from the end starts over at the trim")
    }
}
