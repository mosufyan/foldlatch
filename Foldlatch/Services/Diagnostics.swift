import Foundation
import MetricKit

/// Apple's crash and hang reports, kept on this phone. They leave only if the owner reads one and chooses to send it.
final class Diagnostics: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = Diagnostics()
    private var folder: URL { URL.cachesDirectory.appending(path: "diagnostics") }
    func start() { MXMetricManager.shared.add(self) }
    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for p in payloads { try? p.jsonRepresentation().write(to: folder.appending(path: "\(Int(p.timeStampEnd.timeIntervalSince1970)).json"), options: [.atomic, .completeFileProtection]) }
    }
    func reports() -> [URL] { ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).sorted { $0.lastPathComponent > $1.lastPathComponent } }
    func clear() { try? FileManager.default.removeItem(at: folder) }
}
