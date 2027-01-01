import CoreContracts
import CoreGraphics
import DocumentStore

enum SelectionHandle: Hashable, CaseIterable {
    case topLeft, topRight, bottomRight, bottomLeft
    case top, right, bottom, left
    case rotate
    /// The ends of a line or arrow.
    case start, end
    /// Anywhere inside: moves the selection.
    case body

    static let corners: [SelectionHandle] = [.topLeft, .topRight, .bottomRight, .bottomLeft]
    static let sides: [SelectionHandle] = [.top, .right, .bottom, .left]

    /// Place across the selection, 0...1. Nil when it does not sit on the outline.
    var unit: CGPoint? {
        switch self {
        case .topLeft: CGPoint(x: 0, y: 0)
        case .topRight: CGPoint(x: 1, y: 0)
        case .bottomRight: CGPoint(x: 1, y: 1)
        case .bottomLeft: CGPoint(x: 0, y: 1)
        case .top: CGPoint(x: 0.5, y: 0)
        case .right: CGPoint(x: 1, y: 0.5)
        case .bottom: CGPoint(x: 0.5, y: 1)
        case .left: CGPoint(x: 0, y: 0.5)
        case .rotate, .start, .end, .body: nil
        }
    }
}

/// The box around a selection in page space, and what dragging its handles does.
struct SelectionFrame: Equatable {
    /// Before rotation.
    let rect: CGRect
    /// Radians, clockwise, around the centre of `rect`.
    let rotation: CGFloat
    let handles: Set<SelectionHandle>
    /// Start and end of a single line or arrow. Otherwise empty.
    let ends: [CGPoint]

    init(rect: CGRect, rotation: CGFloat = 0,
         handles: Set<SelectionHandle> = Set(SelectionHandle.corners + [.rotate]), ends: [CGPoint] = []) {
        self.rect = rect
        self.rotation = rotation
        self.handles = handles
        self.ends = ends
    }

    // MARK: Dragging

    /// Page-space transform for a drag of a corner or side. Corners keep the proportions.
    /// No side gets shorter than `minimum`, unless it already is.
    func resizing(_ handle: SelectionHandle, by delta: CGVector, minimum: CGFloat) -> CGAffineTransform {
        guard let unit = handle.unit else { return .identity }
        let turnBack = CGAffineTransform(rotationAngle: -rotation)
        let pull = CGPoint(x: delta.dx, y: delta.dy).applying(turnBack)
        let anchor = CGPoint(x: rect.minX + (1 - unit.x) * rect.width, y: rect.minY + (1 - unit.y) * rect.height)
        /// From the fixed point to the handle.
        let reach = CGPoint(x: (unit.x * 2 - 1) * rect.width, y: (unit.y * 2 - 1) * rect.height)
        var x: CGFloat = 1, y: CGFloat = 1
        if SelectionHandle.corners.contains(handle) {
            let length = reach.x * reach.x + reach.y * reach.y
            guard length > 0.0001 else { return .identity }
            let scale = 1 + (pull.x * reach.x + pull.y * reach.y) / length
            x = max(scale, min(1, minimum / max(rect.width, rect.height)))
            y = x
        } else if unit.y == 0.5 {
            guard rect.width > 0.01 else { return .identity }
            x = max(1 + pull.x / reach.x, min(1, minimum / rect.width))
        } else {
            guard rect.height > 0.01 else { return .identity }
            y = max(1 + pull.y / reach.y, min(1, minimum / rect.height))
        }
        let toLocal = local.inverted()
        return toLocal
            .concatenating(CGAffineTransform(translationX: -anchor.x, y: -anchor.y))
            .concatenating(CGAffineTransform(scaleX: x, y: y))
            .concatenating(CGAffineTransform(translationX: anchor.x, y: anchor.y))
            .concatenating(local)
    }

    /// Turns around the centre. The resulting angle catches every 15 degrees, and more
    /// strongly when level or upright.
    func rotating(from start: CGPoint, to end: CGPoint) -> (transform: CGAffineTransform, isSnapped: Bool) {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        guard start != center, end != center else { return (.identity, false) }
        let turn = atan2(end.y - center.y, end.x - center.x) - atan2(start.y - center.y, start.x - center.x)
        let (angle, isSnapped) = Self.snapped(rotation + turn)
        let transform = CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: angle - rotation)
            .translatedBy(x: -center.x, y: -center.y)
        return (transform, isSnapped)
    }

    static func snapped(_ angle: CGFloat) -> (angle: CGFloat, isSnapped: Bool) {
        let degree = CGFloat.pi / 180
        for (step, reach) in [(90 * degree, 4 * degree), (15 * degree, 2 * degree)] {
            let nearest = (angle / step).rounded() * step
            if abs(angle - nearest) <= reach { return (nearest, true) }
        }
        return (angle, false)
    }

    /// Unrotated space to page space.
    var local: CGAffineTransform {
        CGAffineTransform(translationX: rect.midX, y: rect.midY)
            .rotated(by: rotation)
            .translatedBy(x: -rect.midX, y: -rect.midY)
    }

    /// The outline on screen after the selection was changed by `transform`.
    func quad(moved transform: CGAffineTransform, camera: PageTransform) -> SelectionQuad {
        let place = local.concatenating(transform)
        let corners = SelectionHandle.corners.compactMap(\.unit).map { unit in
            camera.toView(CGPoint(x: rect.minX + unit.x * rect.width, y: rect.minY + unit.y * rect.height)
                .applying(place))
        }
        return SelectionQuad(corners: corners, ends: ends.map { camera.toView($0.applying(transform)) },
                             handles: handles)
    }
}

/// A selection outline in view space. Decides which touches belong to the selection.
struct SelectionQuad: Equatable {
    static let reach: CGFloat = 24
    static let rotateDistance: CGFloat = 32
    /// Shorter sides show no handle in their middle.
    private static let sideNeeds: CGFloat = 72

    /// Top left, top right, bottom right, bottom left of the unrotated selection.
    let corners: [CGPoint]
    let ends: [CGPoint]
    let handles: Set<SelectionHandle>

    var width: CGFloat { Self.distance(corners[0], corners[1]) }
    var height: CGFloat { Self.distance(corners[0], corners[3]) }
    var center: CGPoint { Self.mix(corners[0], corners[2]) }

    /// Box around everything, the rotation handle included.
    var bounds: CGRect {
        let points = (ends.isEmpty ? corners : ends) + [position(of: .rotate)].compactMap { $0 }
        return points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    /// Nil when the handle is not shown.
    func position(of handle: SelectionHandle) -> CGPoint? {
        guard handles.contains(handle) else { return nil }
        switch handle {
        case .topLeft: return corners[0]
        case .topRight: return corners[1]
        case .bottomRight: return corners[2]
        case .bottomLeft: return corners[3]
        case .top: return width >= Self.sideNeeds ? Self.mix(corners[0], corners[1]) : nil
        case .right: return height >= Self.sideNeeds ? Self.mix(corners[1], corners[2]) : nil
        case .bottom: return width >= Self.sideNeeds ? Self.mix(corners[2], corners[3]) : nil
        case .left: return height >= Self.sideNeeds ? Self.mix(corners[3], corners[0]) : nil
        case .rotate:
            let foot = Self.mix(corners[2], corners[3]), down = axes.down
            return CGPoint(x: foot.x + down.x * Self.rotateDistance, y: foot.y + down.y * Self.rotateDistance)
        case .start: return ends.first
        case .end: return ends.last
        case .body: return nil
        }
    }

    /// Nil when the touch is not for the selection and has to reach the page.
    func hit(_ point: CGPoint) -> SelectionHandle? {
        let isInside = contains(point)
        // Handles of a small selection leave room in the middle for moving it.
        let inner = min(Self.reach, min(width, height) * 0.3)
        var best: (handle: SelectionHandle, gap: CGFloat)?
        for handle in SelectionHandle.allCases {
            guard let place = position(of: handle) else { continue }
            let gap = Self.distance(place, point)
            let keepsReach = !ends.isEmpty || handle == .rotate
            guard gap <= (isInside && !keepsReach ? inner : Self.reach), gap < best?.gap ?? .infinity
            else { continue }
            best = (handle, gap)
        }
        return best?.handle ?? (isInside ? .body : nil)
    }

    /// Something small can still be picked up within 44 points.
    private func contains(_ point: CGPoint) -> Bool {
        if ends.count == 2 { return Self.distance(from: point, toLine: ends[0], ends[1]) <= 22 }
        let axes = self.axes, center = self.center
        let offset = CGPoint(x: point.x - center.x, y: point.y - center.y)
        let across = abs(offset.x * axes.right.x + offset.y * axes.right.y)
        let along = abs(offset.x * axes.down.x + offset.y * axes.down.y)
        return across <= max(width, 44) / 2 && along <= max(height, 44) / 2
    }

    /// Unit vectors along the selection. Works for one without width or height.
    private var axes: (right: CGPoint, down: CGPoint) {
        if width > 0.01 {
            let x = (corners[1].x - corners[0].x) / width, y = (corners[1].y - corners[0].y) / width
            return (CGPoint(x: x, y: y), CGPoint(x: -y, y: x))
        }
        guard height > 0.01 else { return (CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 1)) }
        let x = (corners[3].x - corners[0].x) / height, y = (corners[3].y - corners[0].y) / height
        return (CGPoint(x: y, y: -x), CGPoint(x: x, y: y))
    }

    private static func mix(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
        CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(b.x - a.x, b.y - a.y) }

    private static func distance(from p: CGPoint, toLine a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let length = dx * dx + dy * dy
        guard length > 0 else { return distance(p, a) }
        let t = min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / length, 0), 1)
        return distance(p, CGPoint(x: a.x + dx * t, y: a.y + dy * t))
    }
}

/// A line shown while something lines up with the page or another item. Page space.
struct SnapGuide: Equatable {
    let from: CGPoint
    let to: CGPoint
}

enum Snapping {
    /// How much further to move `rect` so that it lines up, and the lines to show for it.
    /// Centres meet centres and edges meet edges.
    static func align(_ rect: CGRect, with others: [CGRect], page: CGSize,
                      reach: CGFloat) -> (offset: CGVector, guides: [SnapGuide]) {
        var x: (gap: CGFloat, at: CGFloat, with: CGRect)?
        var y: (gap: CGFloat, at: CGFloat, with: CGRect)?

        func tryX(_ own: CGFloat, _ target: CGFloat, _ other: CGRect) {
            let gap = target - own
            if abs(gap) <= reach, abs(gap) < abs(x?.gap ?? .infinity) { x = (gap, target, other) }
        }
        func tryY(_ own: CGFloat, _ target: CGFloat, _ other: CGRect) {
            let gap = target - own
            if abs(gap) <= reach, abs(gap) < abs(y?.gap ?? .infinity) { y = (gap, target, other) }
        }

        let sheet = CGRect(origin: .zero, size: page)
        tryX(rect.midX, sheet.midX, sheet)
        tryY(rect.midY, sheet.midY, sheet)
        for other in others {
            tryX(rect.midX, other.midX, other)
            tryY(rect.midY, other.midY, other)
            for target in [other.minX, other.maxX] {
                tryX(rect.minX, target, other)
                tryX(rect.maxX, target, other)
            }
            for target in [other.minY, other.maxY] {
                tryY(rect.minY, target, other)
                tryY(rect.maxY, target, other)
            }
        }

        let offset = CGVector(dx: x?.gap ?? 0, dy: y?.gap ?? 0)
        let moved = rect.offsetBy(dx: offset.dx, dy: offset.dy)
        var guides: [SnapGuide] = []
        if let x {
            let span = moved.union(x.with)
            guides.append(SnapGuide(from: CGPoint(x: x.at, y: span.minY), to: CGPoint(x: x.at, y: span.maxY)))
        }
        if let y {
            let span = moved.union(y.with)
            guides.append(SnapGuide(from: CGPoint(x: span.minX, y: y.at), to: CGPoint(x: span.maxX, y: y.at)))
        }
        return (offset, guides)
    }

    /// The drag of a corner or side, changed so that what is dragged meets the edges and centres of others.
    /// A turned selection is left alone.
    static func resize(_ frame: SelectionFrame, _ handle: SelectionHandle, by delta: CGVector, minimum: CGFloat,
                       with others: [CGRect], page: CGSize, reach: CGFloat) -> (delta: CGVector, guides: [SnapGuide]) {
        guard let unit = handle.unit, abs(frame.rotation) < 0.001 else { return (delta, []) }
        let rect = frame.rect, sheet = CGRect(origin: .zero, size: page)
        func edges(by delta: CGVector) -> CGRect { rect.applying(frame.resizing(handle, by: delta, minimum: minimum)) }
        let dragged = edges(by: delta)
        let edgeX = unit.x == 0 ? dragged.minX : dragged.maxX, edgeY = unit.y == 0 ? dragged.minY : dragged.maxY

        var best: (gap: CGFloat, at: CGFloat, isX: Bool, with: CGRect)?
        func consider(_ target: CGFloat, _ own: CGFloat, isX: Bool, _ other: CGRect) {
            let gap = target - own
            if abs(gap) <= reach, abs(gap) < abs(best?.gap ?? .infinity) { best = (gap, target, isX, other) }
        }
        if unit.x != 0.5 {
            consider(sheet.midX, edgeX, isX: true, sheet)
            for other in others { for x in [other.minX, other.midX, other.maxX] { consider(x, edgeX, isX: true, other) } }
        }
        if unit.y != 0.5 {
            consider(sheet.midY, edgeY, isX: false, sheet)
            for other in others { for y in [other.minY, other.midY, other.maxY] { consider(y, edgeY, isX: false, other) } }
        }
        guard let nearest = best else { return (delta, []) }

        // How far the handle itself has to go for that. A corner keeps the proportions.
        let start = nearest.isX ? rect.minX + unit.x * rect.width : rect.minY + unit.y * rect.height
        let way = nearest.at - start
        var caught = CGVector(dx: nearest.isX ? way : 0, dy: nearest.isX ? 0 : way)
        if SelectionHandle.corners.contains(handle) {
            guard rect.width > 0.01, rect.height > 0.01 else { return (delta, []) }
            let reachX = (unit.x * 2 - 1) * rect.width, reachY = (unit.y * 2 - 1) * rect.height
            let growth = nearest.isX ? way / reachX : way / reachY
            caught = CGVector(dx: growth * reachX, dy: growth * reachY)
        }
        let result = edges(by: caught)
        // It may not get there, because nothing gets smaller than the minimum.
        let resultX = unit.x == 0 ? result.minX : result.maxX, resultY = unit.y == 0 ? result.minY : result.maxY
        guard abs((nearest.isX ? resultX : resultY) - nearest.at) < 0.01 else { return (delta, []) }
        let span = result.union(nearest.with)
        let guide = nearest.isX
            ? SnapGuide(from: CGPoint(x: nearest.at, y: span.minY), to: CGPoint(x: nearest.at, y: span.maxY))
            : SnapGuide(from: CGPoint(x: span.minX, y: nearest.at), to: CGPoint(x: span.maxX, y: nearest.at))
        return (caught, [guide])
    }
}
