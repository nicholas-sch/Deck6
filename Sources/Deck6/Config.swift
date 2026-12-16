import Foundation

// MARK: - Model (§10)

enum RotationInterval: String, Codable, CaseIterable {
    case every30Minutes = "30m"
    case everyHour = "1h"
    case every6Hours = "6h"
    case everyDay = "1d"
    case never = "never"

    var seconds: TimeInterval? {
        switch self {
        case .every30Minutes: return 30 * 60
        case .everyHour: return 60 * 60
        case .every6Hours: return 6 * 60 * 60
        case .everyDay: return 24 * 60 * 60
        case .never: return nil
        }
    }

    var title: String {
        switch self {
        case .every30Minutes: return "Every 30 Minutes"
        case .everyHour: return "Every Hour"
        case .every6Hours: return "Every 6 Hours"
        case .everyDay: return "Every Day"
        case .never: return "Never"
        }
    }
}

struct ConfigPoint: Codable {
    var x: Double
    var y: Double
}

struct FolderConfig: Codable {
    var id: String
    var path: String
    var bookmark: String?
    var interval: RotationInterval
    var currentImage: String?
    var lastChanged: Date?
}

extension FolderConfig {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        path = try c.decode(String.self, forKey: .path)
        bookmark = try? c.decodeIfPresent(String.self, forKey: .bookmark)
        interval = (try? c.decodeIfPresent(RotationInterval.self, forKey: .interval)) ?? .everyHour
        currentImage = try? c.decodeIfPresent(String.self, forKey: .currentImage)
        lastChanged = try? c.decodeIfPresent(Date.self, forKey: .lastChanged)
    }
}

struct WidgetConfig: Codable {
    var display: String?
    var origin: ConfigPoint
    /// The same position as fractions (0…1) of the room the widget can move in on its display,
    /// so it lands in the same place on another display while its own is missing (§5.5).
    var relative: ConfigPoint?
    var size: Double?
    var shape: String
    var currentFolder: Int
    var folders: [FolderConfig]

    static func makeDefault() -> WidgetConfig {
        WidgetConfig(display: nil, origin: ConfigPoint(x: 24, y: 24), relative: nil, size: nil,
                     shape: "square", currentFolder: 0, folders: [])
    }
}

extension WidgetConfig {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        display = try? c.decodeIfPresent(String.self, forKey: .display)
        origin = (try? c.decodeIfPresent(ConfigPoint.self, forKey: .origin)) ?? ConfigPoint(x: 24, y: 24)
        relative = try? c.decodeIfPresent(ConfigPoint.self, forKey: .relative)
        size = try? c.decodeIfPresent(Double.self, forKey: .size)
        shape = (try? c.decodeIfPresent(String.self, forKey: .shape)) ?? "square"
        currentFolder = (try? c.decodeIfPresent(Int.self, forKey: .currentFolder)) ?? 0
        folders = (try? c.decodeIfPresent([FolderConfig].self, forKey: .folders)) ?? []
    }
}

struct AppConfig: Codable {
    var schemaVersion: Int
    var openAtLogin: Bool
    var widgets: [WidgetConfig]

    static func makeDefault() -> AppConfig {
        AppConfig(schemaVersion: 1, openAtLogin: false, widgets: [])
    }
}

extension AppConfig {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = (try? c.decodeIfPresent(Int.self, forKey: .schemaVersion)) ?? 1
        openAtLogin = (try? c.decodeIfPresent(Bool.self, forKey: .openAtLogin)) ?? false
        widgets = (try? c.decodeIfPresent([WidgetConfig].self, forKey: .widgets)) ?? []
    }
}

/// A folder's shuffled order, saved in `order/<folder-id>.json` (§6.4, Appendix A).
struct ShuffleBag: Codable {
    var order: [String] = []
    var position: Int = 0
    var history: [String] = []

    var current: String? {
        order.indices.contains(position) ? order[position] : nil
    }
}

// MARK: - Store

/// Loads and saves `config.json` and the shuffle bags. Saves are debounced to at most once per
/// second and written atomically, so a crash can't corrupt the file (§10).
final class ConfigStore {
    private(set) var config = AppConfig.makeDefault()
    /// No settings file yet: Deck6's very first launch (or its folder was deleted).
    private(set) var isFirstLaunch = false

    let directory: URL
    private var configURL: URL { directory.appendingPathComponent("config.json") }
    private var orderDirectory: URL { directory.appendingPathComponent("order", isDirectory: true) }

    private var dirtyConfig = false
    private var dirtyBags: [String: ShuffleBag] = [:]
    private var saveTimer: Timer?

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        directory = base.appendingPathComponent("Deck6", isDirectory: true)
    }

    func load() {
        try? FileManager.default.createDirectory(at: orderDirectory, withIntermediateDirectories: true)
        guard let data = try? Data(contentsOf: configURL) else {
            isFirstLaunch = !FileManager.default.fileExists(atPath: configURL.path)
            return
        }
        do {
            config = try Self.decoder.decode(AppConfig.self, from: data)
        } catch {
            // Damaged file: keep it as a backup and start fresh (§9).
            let stamp = Int(Date().timeIntervalSince1970)
            let backup = directory.appendingPathComponent("config.damaged-\(stamp).json")
            try? FileManager.default.moveItem(at: configURL, to: backup)
            NSLog("Deck6: config.json was damaged, saved as %@", backup.lastPathComponent)
            config = AppConfig.makeDefault()
        }
    }

    func update(_ change: (inout AppConfig) -> Void) {
        change(&config)
        dirtyConfig = true
        scheduleSave()
    }

    func loadBag(id: String) -> ShuffleBag? {
        if let pending = dirtyBags[id] { return pending }
        guard let data = try? Data(contentsOf: bagURL(id)) else { return nil }
        return try? Self.decoder.decode(ShuffleBag.self, from: data)
    }

    func saveBag(_ bag: ShuffleBag, id: String) {
        dirtyBags[id] = bag
        scheduleSave()
    }

    func deleteBag(id: String) {
        dirtyBags[id] = nil
        try? FileManager.default.removeItem(at: bagURL(id))
    }

    func flush() {
        saveTimer?.invalidate()
        saveTimer = nil
        try? FileManager.default.createDirectory(at: orderDirectory, withIntermediateDirectories: true)
        if dirtyConfig, let data = try? Self.encoder.encode(config) {
            try? data.write(to: configURL, options: .atomic)
            dirtyConfig = false
        }
        for (id, bag) in dirtyBags {
            if let data = try? Self.bagEncoder.encode(bag) {
                try? data.write(to: bagURL(id), options: .atomic)
            }
        }
        dirtyBags.removeAll()
    }

    private func scheduleSave() {
        guard saveTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0, repeats: false) { [weak self] _ in
            self?.saveTimer = nil
            self?.flush()
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        saveTimer = timer
    }

    private func bagURL(_ id: String) -> URL {
        orderDirectory.appendingPathComponent("\(id).json")
    }

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return e
    }()

    private static let bagEncoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.withoutEscapingSlashes]
        return e
    }()
}
