import CoreContracts
import CoreGraphics

/// Tool settings as properties, so that controls can bind to them through `@Bindable`.
extension EditorModel {
    var penSharpness: Float {
        get { tools.penStyle.tipSharpness }
        set { send(.setPenStyle(tools.penStyle.with(tipSharpness: newValue))) }
    }
    var penSensitivity: Float {
        get { tools.penStyle.pressureSensitivity }
        set { send(.setPenStyle(tools.penStyle.with(pressureSensitivity: newValue))) }
    }
    var penFlatness: Float {
        get { tools.penStyle.tipFlatness }
        set { send(.setPenStyle(tools.penStyle.with(tipFlatness: newValue))) }
    }
    var penStabilization: Float {
        get { tools.penStyle.stabilization }
        set { send(.setPenStyle(tools.penStyle.with(stabilization: newValue))) }
    }
    var penReactsToRoll: Bool {
        get { tools.penStyle.reactsToRoll }
        set { send(.setPenStyle(tools.penStyle.with(reactsToRoll: newValue))) }
    }
    var penAdjustsWidthBySpeed: Bool {
        get { tools.penStyle.adjustsWidthBySpeed }
        set { send(.setPenStyle(tools.penStyle.with(adjustsWidthBySpeed: newValue))) }
    }
    var penPattern: StrokePattern {
        get { tools.penStyle.pattern }
        set { send(.setPenStyle(tools.penStyle.with(pattern: newValue))) }
    }

    /// A colour of the pen in hand as it will look on this paper.
    func shownPenColor(_ color: InkColor) -> InkColor {
        tools.pen.rendersUnderInk ? color : color.adapted(toDarkPaper: page.paper.isDark)
    }

    var usesDrawAndHold: Bool {
        get { tools.drawAndHold }
        set { setOption(\.drawAndHold, newValue) }
    }
    var usesScribbleToErase: Bool {
        get { tools.scribbleToErase }
        set { setOption(\.scribbleToErase, newValue) }
    }
    var usesCircleToSelect: Bool {
        get { tools.circleToLasso }
        set { setOption(\.circleToLasso, newValue) }
    }
    var drawsWithFinger: Bool {
        get { tools.fingerDraws }
        set { setOption(\.fingerDraws, newValue) }
    }
    var keepsHighlighterStraight: Bool {
        get { tools.straightHighlighter }
        set { setOption(\.straightHighlighter, newValue) }
    }
    var keepsTapeStraight: Bool {
        get { tools.straightTape }
        set { setOption(\.straightTape, newValue) }
    }

    var erasesHighlighterOnly: Bool {
        get { tools.eraser.target == .highlighter }
        set { setEraser(target: newValue ? .highlighter : .everything) }
    }
    var erasesTapeOnly: Bool {
        get { tools.eraser.target == .tape }
        set { setEraser(target: newValue ? .tape : .everything) }
    }
    var eraserReturns: Bool {
        get { tools.eraser.autoDeselect }
        set { setEraser(autoDeselect: newValue) }
    }

    func setEraser(mode: EraserSettings.Mode? = nil, radius: CGFloat? = nil,
                   target: EraserSettings.Target? = nil, autoDeselect: Bool? = nil) {
        let old = tools.eraser
        send(.setEraser(EraserSettings(mode: mode ?? old.mode, radius: radius ?? old.radius,
                                       target: target ?? old.target,
                                       autoDeselect: autoDeselect ?? old.autoDeselect)))
    }

    var showsRuler: Bool {
        get { ruler != nil }
        set {
            ruler = newValue ? .level(at: visibleCenter, zoom: camera.transform.zoom) : nil
        }
    }
}
