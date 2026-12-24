import CoreContracts
import Foundation
import Observation
import SwiftUI

/// Which tools the toolbar shows, and in what order.
struct ToolbarArrangement: Equatable, Sendable {
    private(set) var order = ToolKind.allCases
    private(set) var hidden: Set<ToolKind> = []

    init() {}

    /// Ignores unknown and repeated names. Tools missing from `order` go to the end.
    init(order names: [String], hidden hiddenNames: [String]) {
        var known: [ToolKind] = []
        for kind in names.compactMap(ToolKind.init(rawValue:)) where !known.contains(kind) { known.append(kind) }
        order = known + ToolKind.allCases.filter { !known.contains($0) }
        hidden = Set(hiddenNames.compactMap(ToolKind.init(rawValue:)))
        if hidden.count == order.count { hidden = [] }
    }

    var visible: [ToolKind] { order.filter { !hidden.contains($0) } }

    mutating func move(from source: IndexSet, to destination: Int) {
        order.move(fromOffsets: source, toOffset: destination)
    }

    /// The last visible tool stays.
    mutating func setHidden(_ isHidden: Bool, _ kind: ToolKind) {
        if !isHidden {
            hidden.remove(kind)
        } else if visible != [kind] {
            hidden.insert(kind)
        }
    }
}

/// Paper and size of a new page.
struct PageSetup: Equatable, Sendable, Codable {
    var paper: Paper
    var size: CGSize
}

/// Choices about the chrome that outlive the app. All windows share them.
@MainActor
@Observable
final class ChromeSettings {
    static let shared = ChromeSettings()
    private static let historyLimit = 18
    private static let recentLimit = 6

    private enum Key {
        static let order = "chrome.toolbar.order"
        static let hidden = "chrome.toolbar.hidden"
        static let undoOnRight = "chrome.undoOnRight"
        static let turnsVertically = "chrome.turnsVertically"
        static let pill = "chrome.pillPlace"
        static let history = "chrome.colorHistory"
        static let setups = "chrome.recentSetups"
    }

    @ObservationIgnored private let defaults: UserDefaults

    var toolbar = ToolbarArrangement() {
        didSet {
            defaults.set(toolbar.order.map(\.rawValue), forKey: Key.order)
            defaults.set(toolbar.hidden.map(\.rawValue), forKey: Key.hidden)
        }
    }
    var undoOnRight = false { didSet { defaults.set(undoOnRight, forKey: Key.undoOnRight) } }
    var turnsVertically = false { didSet { defaults.set(turnsVertically, forKey: Key.turnsVertically) } }
    /// Centre of the option pill as a fraction of the free area. Nil is the usual place.
    var pillPlace: CGPoint? {
        didSet { defaults.set(pillPlace.map { [Double($0.x), Double($0.y)] }, forKey: Key.pill) }
    }
    /// Newest first.
    private(set) var colorHistory: [InkColor] = []
    /// Newest first. Imported paper is kept only until the app quits, because its file can be large.
    private(set) var recentSetups: [PageSetup] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let order = defaults.stringArray(forKey: Key.order) {
            toolbar = ToolbarArrangement(order: order, hidden: defaults.stringArray(forKey: Key.hidden) ?? [])
        }
        undoOnRight = defaults.bool(forKey: Key.undoOnRight)
        turnsVertically = defaults.bool(forKey: Key.turnsVertically)
        if let place = defaults.array(forKey: Key.pill) as? [Double], place.count == 2 {
            pillPlace = CGPoint(x: place[0], y: place[1])
        }
        colorHistory = (defaults.stringArray(forKey: Key.history) ?? []).compactMap(InkColor.init(hex:))
        if let data = defaults.data(forKey: Key.setups),
           let setups = try? JSONDecoder().decode([PageSetup].self, from: data) {
            recentSetups = setups
        }
    }

    func remember(_ color: InkColor) {
        colorHistory.removeAll { $0.hex == color.hex }
        colorHistory.insert(color, at: 0)
        colorHistory = Array(colorHistory.prefix(ChromeSettings.historyLimit))
        defaults.set(colorHistory.map(\.hex), forKey: Key.history)
    }

    func remember(_ setup: PageSetup) {
        recentSetups.removeAll { $0 == setup }
        recentSetups.insert(setup, at: 0)
        recentSetups = Array(recentSetups.prefix(ChromeSettings.recentLimit))
        let lasting = recentSetups.filter { $0.paper.template.asset == nil }
        if let data = try? JSONEncoder().encode(lasting) { defaults.set(data, forKey: Key.setups) }
    }
}
