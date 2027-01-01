import Foundation
import MetricKit

/// Keeps the reports iPadOS hands over after the app was closed by a fault or stopped answering.
/// They stay on the iPad, in the app's folder in the Files app, for the owner to look at or send.
public final class CrashReports: NSObject, MXMetricManagerSubscriber, Sendable {
    public static let shared = CrashReports()
    private static let kept = 10

    static var folder: URL { URL.documentsDirectory.appending(path: "Problem reports", directoryHint: .isDirectory) }

    public func start() {
        MXMetricManager.shared.add(self)
    }

    /// iPadOS calls this on a thread of its own, usually right after the next start.
    public func didReceive(_ payloads: [MXDiagnosticPayload]) {
        let faults = payloads.filter { !($0.crashDiagnostics ?? []).isEmpty || !($0.hangDiagnostics ?? []).isEmpty }
        Self.keep(faults.map { $0.jsonRepresentation() }, in: Self.folder, at: Date())
    }

    static func keep(_ reports: [Data], in folder: URL, at date: Date) {
        guard !reports.isEmpty else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let format = Date.VerbatimFormatStyle(
            format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
            timeZone: .current, calendar: Calendar(identifier: .gregorian))
        for (i, report) in reports.enumerated() {
            let name = "Inkwell \(date.formatted(format))\(i == 0 ? "" : " \(i + 1)").json"
            try? report.write(to: folder.appending(path: name), options: .atomic)
        }
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? [])
            .filter { $0.hasPrefix("Inkwell ") && $0.hasSuffix(".json") }.sorted()
        for name in names.dropLast(Self.kept) {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
    }
}
