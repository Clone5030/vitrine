import Foundation

// What one of Spotify's menus is for: a song, an album or an artist. The sheet names it only in words, but its rows'
// actions hold it: song credits, add to playlist and follow keep the URI in a field of their own. The rows are the table's
// data source's (ContextMenu_InternalImpl.TableBinder), read by name with Swift reflection; the names are the same in
// 9.1.78, 9.1.90 and 9.2.10. A changed shape, a menu for something else or rows that disagree yield nil.
@objc(SGSheetSong)
public final class SGSheetSong: NSObject {
    @objc public static func uri(_ binder: NSObject) -> String? {
        only(binder, ["TrackCreditsContextMenuAction": "trackUri", "ACUAddToPlaylistAction": "entityURL"], ["spotify:track:"])
    }

    // The album's or the artist's; a song's menu has none of these rows for its album or artist.
    @objc public static func collection(_ binder: NSObject) -> String? {
        only(binder, ["ACUAlbumCollectionAction": "albumURL", "ATPAddToPlaylistAction": "url", "CollectionFollowAction": "entityUri"],
             ["spotify:album:", "spotify:artist:"])
    }

    // The one URI that the rows named in `fields` hold in the field given with each.
    private static func only(_ binder: NSObject, _ fields: [String: String], _ prefixes: [String]) -> String? {
        var uris = Set<String>()
        for rows in Mirror(reflecting: binder).children where rows.label == "priorityItems" || rows.label == "listItems" {
            for row in Mirror(reflecting: rows.value).children {
                guard let item = Mirror(reflecting: row.value).children.first?.value,
                      let action = (field(item, "data") as? NSObject).flatMap(unwrapped),
                      let label = fields[name(action)],
                      let uri = (field(action, label) as? URL)?.absoluteString,
                      prefixes.contains(where: uri.hasPrefix) else { continue }
                uris.insert(uri)
            }
        }
        return uris.count == 1 ? uris.first : nil
    }

    // The rows of a menu from Spotify's older factories come wrapped; 9.2 tells the action that is run apart.
    private static func unwrapped(_ action: NSObject) -> NSObject? {
        guard name(action) == "SPTContextMenuTaskAction" else { return action }
        let getter = ["resolvedAction", "action"].map(NSSelectorFromString).first(where: action.responds)
        return getter.flatMap { action.perform($0)?.takeUnretainedValue() } as? NSObject
    }

    private static func name(_ value: Any) -> String {
        String(describing: type(of: value))
    }

    // The field can be a superclass's, as the follow row's is.
    private static func field(_ value: Any, _ label: String) -> Any? {
        var mirror: Mirror? = Mirror(reflecting: value)
        while let fields = mirror {
            if let found = fields.children.first(where: { $0.label == label }) { return found.value }
            mirror = fields.superclassMirror
        }
        return nil
    }
}
