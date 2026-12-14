import CryptoKit
import Foundation

/// Encrypted temporary sound of one recording leg. It exists only so that a crash or a recogniser failure loses nothing.
/// Record: length (4 bytes), then a sealed box of time (8 bytes) and samples.
public final class AudioSpool: @unchecked Sendable {
    public struct Info: Codable, Sendable, Equatable {
        public var noteID: String; public var channel: Channel; public var offset: Double; public var locale: String
        public init(noteID: String, channel: Channel, offset: Double, locale: String) { self.noteID = noteID; self.channel = channel; self.offset = offset; self.locale = locale }
    }

    public let file: URL
    private let key: SymmetricKey
    private let handle: FileHandle
    private let lock = NSLock()
    private var waiting: [AudioChunk] = []
    private var waitingSeconds = 0.0

    public init(folder: URL, info: Info, key: SymmetricKey) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        file = folder.appending(path: "\(UUID().uuidString).spool")
        self.key = key
        guard FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw SpeechError.failed(tr("Can't save an audio backup", "אי אפשר לשמור גיבוי של הקול")) }
        handle = try FileHandle(forWritingTo: file)
        try write(try JSONEncoder().encode(info))
    }

    /// At most one second of sound waits in memory.
    public func append(_ chunk: AudioChunk) throws {
        try lock.withLock {
            waiting.append(chunk)
            waitingSeconds += chunk.duration
            if waitingSeconds >= 1 { try flush() }
        }
    }

    private func flush() throws {
        for chunk in waiting {
            var data = Data()
            withUnsafeBytes(of: chunk.time) { data.append(contentsOf: $0) }
            chunk.samples.withUnsafeBytes { data.append(contentsOf: $0) }
            try write(data)
        }
        waiting = []
        waitingSeconds = 0
    }

    private func write(_ data: Data) throws {
        guard let sealed = try AES.GCM.seal(data, using: key).combined else { return }
        var record = Data()
        withUnsafeBytes(of: UInt32(sealed.count).littleEndian) { record.append(contentsOf: $0) }
        record.append(sealed)
        try handle.write(contentsOf: record)
    }

    /// Everything from `time` on, including what is still in memory.
    public func chunks(from time: Double) throws -> [AudioChunk] {
        try lock.withLock { try flush() }
        return try Self.read(file, key: key).chunks.filter { $0.time + $0.duration > time }
    }

    public func close() { lock.withLock { try? flush(); try? handle.close() } }
    public func remove() { close(); try? FileManager.default.removeItem(at: file) }

    /// A record cut short by a crash ends the file quietly; everything before it is kept.
    // ponytail: loads the whole leg (115 MB an hour); stream records if multi-hour recovery strains memory
    public static func read(_ file: URL, key: SymmetricKey) throws -> (info: Info, chunks: [AudioChunk]) {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        var cursor = data.startIndex, records: [Data] = []
        while cursor + 4 <= data.endIndex {
            let length = Int(data[cursor..<cursor + 4].withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) })
            guard length > 0, cursor + 4 + length <= data.endIndex, let box = try? AES.GCM.SealedBox(combined: data[cursor + 4..<cursor + 4 + length]), let plain = try? AES.GCM.open(box, using: key) else { break }
            records.append(plain)
            cursor += 4 + length
        }
        guard let first = records.first else { throw SpeechError.failed(tr("The backup file is empty", "קובץ הגיבוי ריק")) }
        return (try JSONDecoder().decode(Info.self, from: first), records.dropFirst().compactMap { record in
            guard record.count >= 8 else { return nil }
            let time = record.prefix(8).withUnsafeBytes { $0.loadUnaligned(as: Double.self) }
            return AudioChunk(time: time, samples: Data(record.dropFirst(8)).withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) })
        })
    }

    public static func leftovers(in folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []).filter { $0.pathExtension == "spool" }
            .sorted { ((try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast) < ((try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast) }
    }

    /// The key lives in the app's own Keychain item, or beside the data in a test home.
    public static func key(secrets: any SecretStore) throws -> SymmetricKey {
        if let text = secrets.read("spool-key"), let data = Data(base64Encoded: text), data.count == 32 { return SymmetricKey(data: data) }
        let key = SymmetricKey(size: .bits256)
        try secrets.write("spool-key", key.withUnsafeBytes { Data($0) }.base64EncodedString())
        return key
    }
}
