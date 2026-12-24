import SwiftUI

/// Marks on the main canvas which part of the page the zoom window shows. A finger drags the frame
/// or, at its lower right corner, resizes it. The pencil writes straight through it.
/// Belongs over the main canvas and must have the same bounds.
struct ZoomWindowFrame: View {
    let model: EditorModel

    private static let cornerReach: CGFloat = 26

    var body: some View {
        let rect = magnified
        ZStack(alignment: .topLeading) {
            Color.clear
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(Color.accentColor, lineWidth: 2)
                .background(Color.accentColor.opacity(0.06))
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
            Circle()
                .fill(Color.accentColor)
                .stroke(.white, lineWidth: 2)
                .frame(width: 14, height: 14)
                .offset(x: rect.maxX - 8, y: rect.maxY - 8)
            FingerDragArea(surface: CanvasHostView.self, contains: contains, onDrag: drag)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var magnified: CGRect { model.camera.transform.toView(model.zoomWindow.geometry.rect) }

    private func isOnCorner(_ point: CGPoint) -> Bool {
        let corner = CGPoint(x: magnified.maxX, y: magnified.maxY)
        return hypot(point.x - corner.x, point.y - corner.y) <= Self.cornerReach
    }

    /// While fingers draw, only the border can be dragged.
    private func contains(_ point: CGPoint) -> Bool {
        if isOnCorner(point) { return true }
        guard model.tools.fingerDraws else { return magnified.contains(point) }
        return magnified.insetBy(dx: -16, dy: -16).contains(point) && !magnified.insetBy(dx: 16, dy: 16).contains(point)
    }

    private func drag(_ drag: FingerDrag) {
        switch drag {
        case .began(let point):
            model.zoomWindow.beginFrameDrag(resizes: isOnCorner(point))
        case .moved(let delta, _, _):
            let zoom = model.camera.transform.zoom
            model.zoomWindow.dragFrame(by: CGVector(dx: delta.dx / zoom, dy: delta.dy / zoom))
        case .ended:
            model.zoomWindow.endFrameDrag()
        }
    }
}
