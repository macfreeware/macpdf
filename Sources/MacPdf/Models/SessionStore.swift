import Foundation

/// Where the reader was in a document: page, point on the page (top-left of the view) and zoom.
struct ReadingPosition: Codable, Equatable {
    var pageIndex: Int
    var x: Double
    var y: Double
    var scale: Double
}

/// Open tabs of the last run, and the last position in every recently read PDF.
/// Kept in UserDefaults as JSON; paths only (MacPdf is not sandboxed).
enum SessionStore {
    struct Session: Codable {
        var paths: [String]
        var selectedPath: String?
        /// The right pane's document when the dual view was open.
        var rightPath: String?
    }

    private static let sessionKey = "MacPdf.session"
    private static let positionsKey = "MacPdf.positions"
    /// The most recently read files are kept; older positions are forgotten.
    static let maxPositions = 300

    private struct StoredPosition: Codable {
        var path: String
        var position: ReadingPosition
    }

    static func loadSession(defaults: UserDefaults = .standard) -> Session? {
        guard let data = defaults.data(forKey: sessionKey) else { return nil }
        return try? JSONDecoder().decode(Session.self, from: data)
    }

    static func saveSession(_ session: Session, defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(session) {
            defaults.set(data, forKey: sessionKey)
        }
    }

    static func clearSession(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: sessionKey)
    }

    static func position(for url: URL, defaults: UserDefaults = .standard) -> ReadingPosition? {
        let path = url.standardizedFileURL.path
        return loadPositions(defaults).first(where: { $0.path == path })?.position
    }

    static func savePosition(_ position: ReadingPosition, for url: URL, defaults: UserDefaults = .standard) {
        let path = url.standardizedFileURL.path
        var list = loadPositions(defaults).filter { $0.path != path }
        list.insert(StoredPosition(path: path, position: position), at: 0)
        if list.count > maxPositions { list = Array(list.prefix(maxPositions)) }
        if let data = try? JSONEncoder().encode(list) {
            defaults.set(data, forKey: positionsKey)
        }
    }

    static func clearPositions(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: positionsKey)
    }

    private static func loadPositions(_ defaults: UserDefaults) -> [StoredPosition] {
        guard let data = defaults.data(forKey: positionsKey) else { return [] }
        return (try? JSONDecoder().decode([StoredPosition].self, from: data)) ?? []
    }
}
