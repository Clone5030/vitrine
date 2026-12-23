import Foundation

// The song one of Spotify's menus is for. The sheet names it only in words, but its rows' actions hold it: song
// credits and add to playlist keep the URI in a field of their own. The rows are the table's data source's
// (ContextMenu_InternalImpl.TableBinder), read by name with Swift reflection; the names are the same in 9.1.78,
// 9.1.90 and 9.2.10. A changed shape, a menu for something else or rows that disagree yield nil.
@objc(SGSheetSong)
public final class SGSheetSong: NSObject {
    @objc public static func uri(_ binder: NSObject) -> String? {
        var uris = Set<String>()
        for rows in Mirror(reflecting: binder).children where rows.label == "priorityItems" || rows.label == "listItems" {
            for row in Mirror(reflecting: rows.value).children {
                guard let item = Mirror(reflecting: row.value).children.first?.value,
                      let action = field(item, "data") as? NSObject,
                      let uri = song(action) else { continue }
                uris.insert(uri)
            }
        }
        return uris.count == 1 ? uris.first : nil
    }

    private static func song(_ row: NSObject) -> String? {
        var action = row
        // The rows of a menu from Spotify's older factories come wrapped; 9.2 tells the action that is run apart.
        if name(row) == "SPTContextMenuTaskAction" {
            let getter = ["resolvedAction", "action"].map(NSSelectorFromString).first(where: row.responds)
            guard let inner = getter.flatMap({ row.perform($0)?.takeUnretainedValue() }) as? NSObject else { return nil }
            action = inner
        }
        guard let label = ["TrackCreditsContextMenuAction": "trackUri", "ACUAddToPlaylistAction": "entityURL"][name(action)],
              let uri = (field(action, label) as? URL)?.absoluteString, uri.hasPrefix("spotify:track:") else { return nil }
        return uri
    }

    private static func name(_ value: Any) -> String {
        String(describing: type(of: value))
    }

    private static func field(_ value: Any, _ label: String) -> Any? {
        Mirror(reflecting: value).children.first { $0.label == label }?.value
    }
}
