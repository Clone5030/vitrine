// The DJ's introductions in other words, by Apple Intelligence's language model on the iPhone (iOS 26). It gets a ready-made
// line, which says only what is true, and SGDJWritten (SGDJLines.h) checks what comes back. Nothing leaves the phone.
import Foundation
import FoundationModels

@objc(SGDJWriting)
public final class SGDJWriting: NSObject {
    // Whether this iPhone has the model, switched on and downloaded, and it knows `language`.
    @objc(knows:) public static func knows(_ language: String) -> Bool {
        if #available(iOS 26.0, *) {
            let model = SystemLanguageModel.default
            return model.availability == .available && model.supportsLocale(Locale(identifier: language))
        }
        return false
    }

    // `done` runs on the main queue, with nil and an error when the model gave nothing. What comes back stops the model.
    @objc public static func write(_ asked: String, done: @escaping (String?, Error?) -> Void) -> () -> Void {
        guard #available(iOS 26.0, *) else {
            done(nil, nil)
            return {}
        }
        let task = Task {
            let session = LanguageModelSession(model: SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations))
            do {
                let text = try await session.respond(to: asked, options: GenerationOptions(sampling: .random(probabilityThreshold: 0.9), temperature: 1, maximumResponseTokens: 120)).content
                await MainActor.run { done(text, nil) }
            } catch {
                await MainActor.run { done(nil, error) }
            }
        }
        return { task.cancel() }
    }
}
