import Foundation

public struct ShiftTallyData: Equatable {
    public var ledger: Ledger
    public var settings: PaySettings

    public init(ledger: Ledger = Ledger(), settings: PaySettings = PaySettings()) {
        self.ledger = ledger
        self.settings = settings
    }
}

public struct LedgerFile {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func load() throws -> Ledger {
        try loadData().ledger
    }

    public func loadData() throws -> ShiftTallyData {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return ShiftTallyData()
        }
        return try Self.decode(data)
    }

    public func save(_ ledger: Ledger) throws {
        var data = try loadData()
        data.ledger = ledger
        try saveData(data)
    }

    public func saveData(_ data: ShiftTallyData) throws {
        let bytes = try Self.encode(data)
        var directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS)
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try directory.setResourceValues(resourceValues)
        try bytes.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try bytes.write(to: url, options: .atomic)
        #endif
    }

    public static func decode(_ bytes: Data) throws -> ShiftTallyData {
        let content = try JSONDecoder().decode(Contents.self, from: bytes)
        let settings: PaySettings
        switch content.version {
        case 1:
            settings = PaySettings()
        case 2:
            guard let saved = content.settings else { throw FileError.missingSettings }
            settings = try saved.validated()
        default:
            throw FileError.unsupportedVersion
        }
        return try ShiftTallyData(ledger: Ledger(shifts: content.shifts), settings: settings)
    }

    public static func encode(_ data: ShiftTallyData) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let content = try Contents(version: 2, shifts: data.ledger.shifts, settings: data.settings.validated())
        return try encoder.encode(content)
    }

    public static func decodeBackup(_ bytes: Data, now: Date) throws -> ShiftTallyData {
        let data = try decode(bytes)
        try data.ledger.validateForRestore(at: now)
        return data
    }

    private struct Contents: Codable {
        let version: Int
        let shifts: [Shift]
        let settings: PaySettings?
    }

    private enum FileError: LocalizedError {
        case unsupportedVersion, missingSettings

        var errorDescription: String? {
            switch self {
            case .unsupportedVersion: "This version of Shift Tally can’t open the saved log."
            case .missingSettings: "This backup is missing its pay settings."
            }
        }
    }
}
