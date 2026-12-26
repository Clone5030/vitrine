// A search result, from the model Spotify drew its row from, a Search.Entity.Album, .Track, .Artist or .Playlist of
// Search_SearchviewKit. The row's own Element view keeps it in `runtime.props.entity` on the page typed into, and on the
// results page in `runtime.props`, an enum of the kinds of row, whose value has its own `props.entity`. Mirror loads each
// stored property up to the one asked for. Main thread only.
import UIKit

@objc(SGRSearchResultAlbum)
final class SGRSearchResultAlbum: NSObject {
    // [link, title, artist] of the album, or of the song's album, in `element`; nil for any other result.
    @objc(albumIn:) static func album(in element: UIView) -> [String]? {
        let child = SGRHomeCardAlbum.child
        guard let entity = entity(in: element), let artists = child(entity, "artists"), let first = Mirror(reflecting: artists).children.first?.value,
              let artist = child(first, "name") as? String else { return nil }
        let album = child(entity, "album") ?? entity
        guard let link = (child(album, "uri") as? URL)?.absoluteString, link.hasPrefix("spotify:album:"),
              let title = child(album, "name") as? String else { return nil }
        return [link, title, artist]
    }

    // [uri, picture] of the result in `element`: its spotify: address and the address of its picture ("" for none),
    // which Spotify names at the smallest size.
    @objc(resultIn:) static func result(in element: UIView) -> [String]? {
        let child = SGRHomeCardAlbum.child
        guard let entity = entity(in: element), let uri = (child(entity, "uri") as? URL)?.absoluteString else { return nil }
        return [uri, (child(entity, "imageURI") as? URL)?.absoluteString ?? ""]
    }

    private static func entity(in element: UIView) -> Any? {
        let child = SGRHomeCardAlbum.child
        guard let runtime = child(element, "runtime"), let props = child(runtime, "props") else { return nil }
        return child(props, "entity") ?? resultsEntity(props)
    }

    private static func resultsEntity(_ props: Any) -> Any? {
        guard let row = Mirror(reflecting: props).children.first?.value,
              let rowProps = SGRHomeCardAlbum.child(row, "props") else { return nil }
        return SGRHomeCardAlbum.child(rowProps, "entity")
    }
}
