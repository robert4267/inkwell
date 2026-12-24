import CoreContracts

/// One stroke in progress: final samples, samples awaiting corrections, and guesses.
struct StrokeAccumulator: Sendable {
    struct Sample: Sendable {
        var point: StrokePoint
        /// Nil once the sample is final.
        var estimationIndex: Int?
        /// Corrections keep the original location unless it was itself an estimate,
        /// because the page may have scrolled since the sample was taken.
        let awaitsLocation: Bool

        init(point: StrokePoint, estimationIndex: Int? = nil, awaitsLocation: Bool = false) {
            self.point = point
            self.estimationIndex = estimationIndex
            self.awaitsLocation = awaitsLocation
        }
    }

    let id: StrokeID
    private(set) var style: InkStyle
    private(set) var committed: [StrokePoint] = []
    private(set) var pending: [Sample] = []
    private(set) var predicted: [StrokePoint] = []
    private(set) var generation: UInt64 = 0

    init(id: StrokeID = StrokeID(), style: InkStyle) {
        self.id = id
        self.style = style
    }

    var isSettled: Bool { pending.isEmpty }

    /// Every real sample with the best values known so far.
    var stroke: Stroke {
        Stroke(id: id, style: style, points: committed + pending.map(\.point))
    }

    var live: LiveStroke {
        LiveStroke(id: id, style: style, committed: committed,
                   pendingEstimates: pending.map(\.point), predicted: predicted,
                   generation: generation)
    }

    /// Also drops the predictions, which the new samples replace.
    mutating func append(_ samples: [Sample]) {
        generation += 1
        predicted.removeAll()
        pending.append(contentsOf: samples)
        commitSettled()
    }

    mutating func replacePredictions(_ points: [StrokePoint]) {
        generation += 1
        predicted = points
    }

    /// Returns false when no sample is waiting on `index`.
    mutating func resolve(_ index: Int, with update: StrokePoint, isFinal: Bool = true) -> Bool {
        guard let i = pending.firstIndex(where: { $0.estimationIndex == index }) else { return false }
        generation += 1
        let old = pending[i].point
        let moves = pending[i].awaitsLocation
        pending[i].point = StrokePoint(x: moves ? update.x : old.x, y: moves ? update.y : old.y,
                                       force: update.force, altitude: update.altitude,
                                       azimuth: update.azimuth, rollAngle: update.rollAngle,
                                       timestamp: old.timestamp)
        if isFinal {
            pending[i].estimationIndex = nil
            commitSettled()
        }
        return true
    }

    /// Puts a finished shape in place of everything drawn so far. Corrections for the replaced
    /// samples no longer find anything to correct.
    mutating func replace(with points: [StrokePoint]) {
        generation += 1
        style = ShapeRecognizer.style(for: style)
        committed = points
        pending.removeAll()
        predicted.removeAll()
    }

    /// Late corrections may still be applied with `resolve` afterwards.
    mutating func finish() -> Stroke {
        generation += 1
        predicted.removeAll()
        return stroke
    }

    private mutating func commitSettled() {
        let settled = pending.prefix(while: { $0.estimationIndex == nil }).count
        guard settled > 0 else { return }
        committed.append(contentsOf: pending[..<settled].map(\.point))
        pending.removeFirst(settled)
    }
}
