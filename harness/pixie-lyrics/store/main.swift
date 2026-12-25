// What OfflineLyricsStore.swift says of a table it cannot read, and of one with nothing in it.
import Foundation

let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
let table = folder.appendingPathComponent("lyrics_offline.sqlite3")
precondition(table.path.contains("/build/store-home/"), "not in the check's own home")

func saved() -> [String]? {
    let read = DispatchSemaphore(value: 0)
    var ids: [String]? = []
    SGOfflineLyricsStore.statistics { found, _ in ids = found; read.signal() }
    read.wait()
    return ids
}

func check(_ ok: Bool, _ what: String) {
    print(ok ? "  ok  \(what)" : "FAILED: \(what)")
    if !ok { exit(1) }
}

// A folder in its place cannot be opened as a database.
try FileManager.default.createDirectory(at: table, withIntermediateDirectories: true)
check(saved() == nil, "a table that cannot be read is not one with nothing saved")
try FileManager.default.removeItem(at: table)
check(saved() == [], "and one with nothing saved is read as that, once it can be")
