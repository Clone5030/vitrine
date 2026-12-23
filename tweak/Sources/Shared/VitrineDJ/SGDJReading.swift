// What Apple Intelligence's language model (iOS 26, on the iPhones that have it) makes of a request. Swift only, and
// nothing leaves the phone. The model is small: it names songs and artists of its own, so SGDJRequest.m takes only the
// names that are in the listener's words, and the songs come from the playlists its searches find.
import Foundation
import FoundationModels

@objc(SGDJReading)
public final class SGDJReading: NSObject {
    @objc public var names: [String] = []      // artists, songs and albums the listener may have named
    @objc public var avoid: [String] = []      // artists and genres to leave out
    @objc public var searches: [String] = []   // titles of playlists that suit the request, best first

    // Whether this iPhone has the model, switched on and downloaded.
    @objc public static var available: Bool {
        if #available(iOS 26.0, *) { return SystemLanguageModel.default.availability == .available }
        return false
    }

    // `done` runs on the main queue, with nil when there is no model, it declined, or the words mean nothing. What comes
    // back stops the model, for when its reading is not needed any more.
    @objc public static func of(_ request: String, done: @escaping (SGDJReading?) -> Void) -> () -> Void {
        guard #available(iOS 26.0, *), available else {
            done(nil)
            return {}
        }
        let task = Task {
            let reading = try? await read(request)
            await MainActor.run { done(reading) }
        }
        return { task.cancel() }
    }

    @available(iOS 26.0, *)
    private static func read(_ request: String) async throws -> SGDJReading? {
        let session = LanguageModelSession(model: SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations), instructions: """
            A listener asks a radio DJ for music. You turn the request into searches of a library of playlists, and playlists are found \
            by their titles. Write each search as the title of a playlist that suits the request, in one to three plain English words, \
            with the genre, mood, activity, language or decade the listener means. Add nothing the listener did not ask for. \
            Names of artists and songs go in their own fields, only when the listener wrote them. \
            For someone who wants to feel different than now, search for the mood they want.
            """)
        func list(_ name: String, _ most: Int, _ about: String) -> DynamicGenerationSchema.Property {
            .init(name: name, description: about, schema: DynamicGenerationSchema(arrayOf: DynamicGenerationSchema(type: String.self), minimumElements: 0, maximumElements: most))
        }
        // In this order: genres first make better searches.
        let root = DynamicGenerationSchema(name: "Request", properties: [
            .init(name: "words", description: "Whether the request is made of real words or names, in any language, rather than random letters", schema: DynamicGenerationSchema(type: Bool.self)),
            list("artists", 4, "Artists the listener wrote, spelled right. Empty for most requests."),
            list("songs", 2, "Song or album titles the listener wrote. Empty for most requests."),
            list("genres", 3, "Genres that suit the request"),
            list("avoid", 3, "Artists or genres the listener wrote they do not want. Empty for most requests."),
            list("searches", 3, "Playlist titles that suit the whole request, best first"),
        ])
        let answer = try await session.respond(to: "The listener asks for: \(request)", schema: try GenerationSchema(root: root, dependencies: []),
                                               options: GenerationOptions(sampling: .greedy, maximumResponseTokens: 200)).content
        guard try answer.value(Bool.self, forProperty: "words") else { return nil }
        func said(_ name: String) throws -> [String] {
            var once: [String] = []
            for text in try answer.value([String].self, forProperty: name) where !text.isEmpty && !once.contains(text) { once.append(text) }
            return once
        }
        let reading = SGDJReading()
        reading.names = try said("artists") + said("songs")
        reading.avoid = try said("avoid")
        reading.searches = try said("searches")
        return reading
    }
}
