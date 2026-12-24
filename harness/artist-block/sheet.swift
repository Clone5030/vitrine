// The shape of Spotify's sheet rows, as its field metadata gives it in 9.1.78, 9.1.90 and 9.2.10.
struct Item { struct UI { let title: String }; var ui: UI; var data: Any?; var body: () -> Void }
enum MenuItem { case action(Item), selection(String), empty }
class SPAction: NSObject {}
final class TrackCreditsContextMenuAction: SPAction { var trackUri: URL; init(_ uri: String) { trackUri = URL(string: uri)! } }
final class ACUAddToPlaylistAction: SPAction { let entityURL: URL; init(_ uri: String) { entityURL = URL(string: uri)! } }
final class GoToAlbumAction: SPAction { let albumURL = URL(string: "spotify:track:notthisone")! }
final class ACUAlbumCollectionAction: SPAction { let albumURL: URL; init(_ uri: String) { albumURL = URL(string: uri)! } }
class ToggleAction: SPAction { let entityUri: URL; init(_ uri: String) { entityUri = URL(string: uri)! } }
final class CollectionFollowAction: ToggleAction {}
@objc(SPTContextMenuTaskAction) final class SPTContextMenuTaskAction: NSObject {
    @objc let action: SPAction?
    init(_ action: SPAction?) { self.action = action }
}
final class TableBinder: NSObject {
    let logger = "logger"
    let onSelection: (MenuItem) -> Void = { _ in }
    var priorityItems: [MenuItem]
    var listItems: [MenuItem]
    init(_ priority: [Any?], _ list: [Any?]) {
        let row = { (data: Any?) in MenuItem.action(Item(ui: .init(title: "row"), data: data, body: {})) }
        priorityItems = priority.map(row) + [.empty]
        listItems = list.map(row) + [.selection("a row of another kind")]
    }
}
let song = "spotify:track:4cOdK2wGLETKBW3PvgPWqT", other = "spotify:track:0VjIjW4GlUZAMYd2vXMi3b"
precondition(SGSheetSong.uri(TableBinder([], [nil, GoToAlbumAction(), TrackCreditsContextMenuAction(song)])) == song)
precondition(SGSheetSong.uri(TableBinder([ACUAddToPlaylistAction(song)], [TrackCreditsContextMenuAction(song)])) == song)
precondition(SGSheetSong.uri(TableBinder([], [SPTContextMenuTaskAction(nil), SPTContextMenuTaskAction(TrackCreditsContextMenuAction(song))])) == song)
precondition(SGSheetSong.uri(TableBinder([ACUAddToPlaylistAction(other)], [TrackCreditsContextMenuAction(song)])) == nil)
precondition(SGSheetSong.uri(TableBinder([ACUAddToPlaylistAction("spotify:album:4eLPsYPBmXABThSJ821sqY")], [])) == nil)
precondition(SGSheetSong.uri(NSObject()) == nil)
let album = "spotify:album:4eLPsYPBmXABThSJ821sqY", artist = "spotify:artist:1Xyo4u8uXC1ZmMpatF05PJ"
precondition(SGSheetSong.collection(TableBinder([], [ACUAlbumCollectionAction(album), GoToAlbumAction()])) == album)
precondition(SGSheetSong.collection(TableBinder([], [CollectionFollowAction(artist)])) == artist)
precondition(SGSheetSong.collection(TableBinder([], [CollectionFollowAction("spotify:user:someone")])) == nil)
precondition(SGSheetSong.collection(TableBinder([ACUAddToPlaylistAction(song)], [TrackCreditsContextMenuAction(song)])) == nil)
print("10 menu song, album and artist checks passed")
