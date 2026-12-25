// Writes a track's lyrics into Spotify's own offline lyrics table, lyrics_offline.sqlite3 in Application Support
// (adapted from EeveeSpotifyReincarnated, GPL). Pixie's build patches Spotify's lyrics repository to read that table
// afresh when offline, so the row shows on Spotify's lyrics page without a connection.
//
// A row is Spotify's own Codable entity, LyricsOfflineDatabaseEntity, encoded by Spotify's own types: the lines are
// decoded with them and stored as they re-encode, so nothing Spotify cannot read goes in. If those types, a round trip
// or the table's columns differ from what this writes, nothing is written. The row a write replaced is kept in
// vitrine_lyrics_projection_v1 and put back when the download is removed, while the row is still ours.
import Foundation
import SQLite3
import UIKit

@objc(SGOfflineLyricsStore)
public final class SGOfflineLyricsStore: NSObject {
    private static let queue = DispatchQueue(label: "Vitrine.OfflineLyrics")
    // Both made on `queue`, on the first write, never at launch: opening the database can wait for Spotify's lock.
    private static var codec: Codec?
    private static var database: Database?

    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    /// Saves the lines (page lines, starts in milliseconds) as the track's row. `done` gets nil when written, else
    /// why not, on the store's queue, and whether a later try can do better: the table could not be written (Spotify held
    /// its lock, the disk is full), and not that Spotify's types do not take these lines.
    @objc public static func save(_ trackID: String, texts: [String], starts: [NSNumber], synced: Bool,
                                  provider: String, done: @escaping (String?, Bool) -> Void) {
        queue.async {
            let entity: Data
            do {
                // Kept only once built: Spotify's types may not be loadable yet on the first try.
                let built = try codec ?? Codec()
                codec = built
                entity = try built.encode(uri: "spotify:track:" + trackID, texts: texts,
                                         starts: starts.map(\.int64Value), synced: synced, provider: provider)
            } catch { done(String(describing: error), false); return }
            do {
                try openDatabase().save("spotify:track:" + trackID, entity)
                done(nil, false)
            } catch { done(String(describing: error), true) }
        }
    }

    /// Puts back what our rows replaced for these tracks, nil for every row of ours. `done` as above.
    @objc public static func remove(_ trackIDs: [String]?, done: @escaping (String?) -> Void) {
        queue.async {
            do {
                try openDatabase().remove(trackIDs?.map { "spotify:track:" + $0 })
                done(nil)
            } catch { done(String(describing: error)) }
        }
    }

    /// What the store holds for Pixie's Lyrics page: the track ids with rows of ours and those rows' bytes. `done`
    /// gets them on the store's queue, nil when the table could not be read.
    @objc public static func statistics(_ done: @escaping ([String]?, Int64) -> Void) {
        queue.async {
            guard let stats = try? openDatabase().statistics() else { done(nil, 0); return }
            done(stats.uris.map { $0.hasPrefix("spotify:track:") ? String($0.dropFirst(14)) : $0 }, stats.bytes)
        }
    }

    /// The lines saved for the track by us (page lines, starts in milliseconds, whether they are line-timed, and the
    /// source named), read back from our own row, for the player when the sources cannot be asked. `done` gets nil
    /// texts when there is no row of ours, on the store's queue.
    @objc public static func lines(_ trackID: String,
                                   done: @escaping ([String]?, [NSNumber], Bool, String?) -> Void) {
        queue.async {
            guard let entity = try? openDatabase().injected("spotify:track:" + trackID),
                  let root = try? JSONSerialization.jsonObject(with: entity) as? [String: Any],
                  let stored = root["lyricsLines"] as? [[String: Any]], !stored.isEmpty else {
                done(nil, [], false, nil)
                return
            }
            let texts = stored.map { $0["text"] as? String ?? "" }
            let starts = stored.map { ($0["startTime"] as? NSNumber) ?? 0 }
            let provider = (root["provider"] as? [String: Any])?["providerDisplayName"] as? String
            done(texts, starts, root["syncType"] as? String == Codec.lineSynced, provider)
        }
    }

    private static func openDatabase() throws -> Database {
        if let database { return database }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let opened = try Database(url: support.appendingPathComponent("lyrics_offline.sqlite3"))
        database = opened
        return opened
    }

    // MARK: Spotify's entity

    private struct Codec {
        private let type: Decodable.Type
        private let colorType: Decodable.Type
        private let colors: [String: Any]
        static let unsynced = "unsynced", lineSynced = "lineSynced"

        init() throws {
            guard let type = _typeByName("18Lyrics_OfflineImpl27LyricsOfflineDatabaseEntityV") as? Decodable.Type,
                  let sync = _typeByName("18Lyrics_OfflineImpl27LyricsOfflineDatabaseEntityV8SyncTypeO") as? Decodable.Type,
                  let color = _typeByName("14Lyrics_DataKit12CodableColorV") as? Decodable.Type else {
                throw Failure(description: "Spotify's offline lyrics types are not in this build")
            }
            self.type = type
            colorType = color
            // The sync type's raw values are what the rows store; check both before writing either.
            for raw in [Self.unsynced, Self.lineSynced] {
                let decoded: any Decodable = try JSONDecoder().decode(sync, from: JSONEncoder().encode(raw))
                guard let encodable = decoded as? Encodable,
                      try JSONDecoder().decode(String.self, from: JSONEncoder().encode(AnyEncodable(encodable))) == raw else {
                    throw Failure(description: "Spotify's sync type does not read \(raw)")
                }
            }
            // Spotify maps a response's colors this way: the active line's to base and bright accent, the line's to
            // subdued. Unsynced lines show in the base color. These are the online defaults over a gray background.
            let background = try Self.nativeColor(0xFF8E_8E93, type: color)
            let white = try Self.nativeColor(0xFFFF_FFFF, type: color)
            colors = ["backgroundBaseColor": background, "backgroundTintedColor": background,
                      "textBaseColor": white, "textSubduedColor": try Self.nativeColor(0xFF00_0000, type: color),
                      "textBrightAccentColor": white, "isDynamicColor": false]
        }

        /// Spotify's CodableColor holds a secure UIColor archive. Check its decoder gives that color back.
        private static func nativeColor(_ argb: UInt32, type: Decodable.Type) throws -> Any {
            let channel = { (shift: UInt32) in CGFloat((argb >> shift) & 0xFF) / 255 }
            let value = UIColor(red: channel(16), green: channel(8), blue: channel(0), alpha: channel(24))
            let archive = try NSKeyedArchiver.archivedData(withRootObject: value, requiringSecureCoding: true)
            let decoded: any Decodable = try JSONDecoder().decode(type, from: JSONEncoder().encode(archive))
            guard let wrapped = Mirror(reflecting: decoded).children.first(where: { $0.label == "wrappedValue" })?.value as? UIColor,
                  wrapped.isEqual(value), let encodable = decoded as? Encodable else {
                throw Failure(description: "Spotify's color type does not round trip")
            }
            return try JSONSerialization.jsonObject(with: JSONEncoder().encode(AnyEncodable(encodable)), options: [.fragmentsAllowed])
        }

        func encode(uri: String, texts: [String], starts: [Int64], synced: Bool, provider: String) throws -> Data {
            guard !texts.isEmpty, texts.count == starts.count else { throw Failure(description: "no lines") }
            // Line timing only when the starts can be: never negative, never going back, and not all 0.
            let timed = synced && starts.allSatisfy { $0 >= 0 } && zip(starts, starts.dropFirst()).allSatisfy { $0 <= $1 }
                && (texts.count <= 1 || starts.contains { $0 > 0 })
            let times = timed ? starts : Array(repeating: 0, count: texts.count)
            let sync = timed ? Self.lineSynced : Self.unsynced
            // Spotify's Line decodes startTime, text and syllables, all required.
            var lines: [[String: Any]] = []
            for (text, time) in zip(texts, times) {
                let line: [String: Any] = ["startTime": NSNumber(value: time), "text": text, "syllables": [Any]()]
                lines.append(line)
            }
            let object: [String: Any] = [
                "trackURI": uri, "lyricsLines": lines, "syncType": sync, "translations": [Any](), "language": "und",
                "isRtlLanguage": false, "colors": colors, "isVocalRemovalAvailable": false,
                "provider": ["provider": "Vitrine", "providerDisplayName": provider, "providerLyricsID": ""],
            ]
            let nativeType = self.type  // a local, so Swift opens the existential
            let decoded: any Decodable = try JSONDecoder().decode(nativeType, from: JSONSerialization.data(withJSONObject: object))
            guard Mirror(reflecting: decoded).children.first(where: { $0.label == "trackURI" })?.value as? String == uri,
                  let encodable = decoded as? Encodable else {
                throw Failure(description: "Spotify's entity does not round trip")
            }
            // Store Spotify's own encoding, and check it kept every line and start.
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let canonical = try encoder.encode(AnyEncodable(encodable))
            guard let root = try JSONSerialization.jsonObject(with: canonical) as? [String: Any],
                  root["syncType"] as? String == sync,
                  let stored = root["lyricsLines"] as? [[String: Any]],
                  stored.compactMap({ $0["text"] as? String }) == texts,
                  stored.compactMap({ ($0["startTime"] as? NSNumber)?.int64Value }) == times else {
                throw Failure(description: "Spotify's entity lost lines")
            }
            return canonical
        }
    }

    /// Encodes a value known only as Encodable at its own type.
    private struct AnyEncodable: Encodable {
        let value: Encodable
        init(_ value: Encodable) { self.value = value }
        func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }
    }

    // MARK: The table

    private final class Database {
        private let db: OpaquePointer
        private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

        init(url: URL) throws {
            var connection: OpaquePointer?
            let status = sqlite3_open_v2(url.path, &connection, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
            guard status == SQLITE_OK, let connection else {
                if let connection { sqlite3_close(connection) }
                throw Failure(description: "cannot open lyrics_offline.sqlite3 (\(status))")
            }
            db = connection
            // Our writes wait for Spotify's instead of failing at once. In WAL mode Spotify's reads never wait for
            // our commits; in the default mode a track read during a commit showed as having no lyrics.
            sqlite3_busy_timeout(db, 2000)
            try execute("PRAGMA journal_mode=WAL")
            try execute("CREATE TABLE IF NOT EXISTS lyrics_entities (track_uri TEXT NOT NULL PRIMARY KEY, entity_data BLOB NOT NULL)")
            // Preparing this checks Spotify's column names before any row changes: another layout is refused.
            sqlite3_finalize(try prepare("SELECT track_uri, entity_data FROM lyrics_entities LIMIT 0"))
            try execute("CREATE TABLE IF NOT EXISTS vitrine_lyrics_projection_v1 (track_uri TEXT NOT NULL PRIMARY KEY, original BLOB, injected BLOB NOT NULL)")
        }

        deinit { sqlite3_close(db) }

        func save(_ uri: String, _ entity: Data) throws {
            try transaction {
                let current = try row(uri)
                // The row to put back: the one we replaced while ours is still there, else whatever is there now.
                var original = current
                if let own = try ownership(uri), current == own.injected { original = own.original }
                try run("INSERT OR REPLACE INTO lyrics_entities (track_uri, entity_data) VALUES (?, ?)", uri, entity)
                try run("INSERT OR REPLACE INTO vitrine_lyrics_projection_v1 (track_uri, original, injected) VALUES (?, ?, ?)",
                        uri, original, entity)
            }
        }

        func remove(_ uris: [String]?) throws {
            try transaction {
                for uri in try uris ?? owned() {
                    guard let own = try ownership(uri) else { continue }
                    // A row Spotify changed or removed since is Spotify's now.
                    if try row(uri) == own.injected {
                        if let original = own.original {
                            try run("INSERT OR REPLACE INTO lyrics_entities (track_uri, entity_data) VALUES (?, ?)", uri, original)
                        } else {
                            try run("DELETE FROM lyrics_entities WHERE track_uri = ?", uri)
                        }
                    }
                    try run("DELETE FROM vitrine_lyrics_projection_v1 WHERE track_uri = ?", uri)
                }
            }
        }

        private func error() -> Failure { Failure(description: String(cString: sqlite3_errmsg(db))) }

        private func execute(_ sql: String) throws {
            guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw error() }
        }

        private func prepare(_ sql: String) throws -> OpaquePointer {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw error() }
            return statement
        }

        private func transaction(_ work: () throws -> Void) throws {
            try execute("BEGIN IMMEDIATE")
            do { try work(); try execute("COMMIT") }
            catch { try? execute("ROLLBACK"); throw error }
        }

        /// Runs `sql` with `values` (String, Data or nil) bound in order, handing each result row to `row`.
        private func query(_ sql: String, _ values: [Any?], row: (OpaquePointer) -> Void = { _ in }) throws {
            let statement = try prepare(sql)
            defer { sqlite3_finalize(statement) }
            for (index, value) in values.enumerated() {
                let position = Int32(index + 1)
                switch value {
                case let text as String: sqlite3_bind_text(statement, position, text, -1, transient)
                case let data as Data:
                    _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, position, $0.baseAddress, Int32($0.count), transient) }
                default: sqlite3_bind_null(statement, position)
                }
            }
            while true {
                switch sqlite3_step(statement) {
                case SQLITE_ROW: row(statement)
                case SQLITE_DONE: return
                default: throw error()
                }
            }
        }

        private func run(_ sql: String, _ values: Any?...) throws { try query(sql, values) }

        private func blob(_ statement: OpaquePointer, _ column: Int32) -> Data? {
            guard sqlite3_column_type(statement, column) != SQLITE_NULL else { return nil }
            let count = Int(sqlite3_column_bytes(statement, column))
            guard count > 0, let bytes = sqlite3_column_blob(statement, column) else { return Data() }
            return Data(bytes: bytes, count: count)
        }

        private func row(_ uri: String) throws -> Data? {
            var found: Data?
            try query("SELECT entity_data FROM lyrics_entities WHERE track_uri = ?", [uri]) { found = blob($0, 0) }
            return found
        }

        private func ownership(_ uri: String) throws -> (original: Data?, injected: Data)? {
            var found: (Data?, Data)?
            try query("SELECT original, injected FROM vitrine_lyrics_projection_v1 WHERE track_uri = ?", [uri]) {
                found = (blob($0, 0), blob($0, 1) ?? Data())
            }
            return found
        }

        /// Our row for the track, while it is still the one Spotify reads (not replaced by Spotify since).
        func injected(_ uri: String) throws -> Data? {
            guard let own = try ownership(uri), try row(uri) == own.injected else { return nil }
            return own.injected
        }

        func statistics() throws -> (uris: [String], bytes: Int64) {
            var uris: [String] = []
            var bytes: Int64 = 0
            try query("SELECT track_uri, length(injected) FROM vitrine_lyrics_projection_v1", []) {
                if let text = sqlite3_column_text($0, 0) { uris.append(String(cString: text)) }
                bytes += sqlite3_column_int64($0, 1)
            }
            return (uris, bytes)
        }

        private func owned() throws -> [String] {
            var uris: [String] = []
            try query("SELECT track_uri FROM vitrine_lyrics_projection_v1", []) {
                if let text = sqlite3_column_text($0, 0) { uris.append(String(cString: text)) }
            }
            return uris
        }
    }
}
