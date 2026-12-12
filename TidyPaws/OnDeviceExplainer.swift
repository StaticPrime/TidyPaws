import Foundation
import TidyPawsKit
#if canImport(FoundationModels)
import FoundationModels
#endif

/// A few plain sentences about something TidyPaws found, written on this Mac by Apple Intelligence's own model from the
/// facts TidyPaws already has. Only the on-device model is used: nothing is sent anywhere. Where Apple Intelligence isn't
/// on, or on macOS 14 and 15, it isn't offered.
enum OnDeviceExplainer {
    /// Whether the on-device model can be asked now.
    static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) { return SystemLanguageModel.default.isAvailable }
        #endif
        return false
    }

    static let instructions = """
        You explain files and folders on a Mac to someone who isn't technical. Use only the facts you're given, and \
        don't guess at anything they don't say. Write two or three short, plain sentences: what it is, which app keeps \
        it if the facts say, and what removing it would mean. Never say something is safe to remove unless the facts \
        say so. Don't use lists, headings or markdown.
        """

    /// What TidyPaws knows about an item, for the model to explain from.
    static func facts(item: ResultItem, group: ResultGroup, tool: TidyPawsKit.Tool, appName: String?, cleaning: String) -> String {
        var lines = ["Name: \(item.name)", "Where: \(Words.path(item.path))", "Found by: \(tool.title), as “\(group.title)”",
                     "What TidyPaws says about this kind of thing: \(group.description)",
                     "Size: \(Words.size(item.bytes)) in \(Words.count(item.files, "file"))",
                     "What cleaning it does: \(cleaning)"]
        if let appName { lines.append("App it belongs to: \(appName)") }
        if let modified = item.modified { lines.append("Last changed: \(Words.ago(modified))") }
        if let used = item.lastUsed { lines.append("Last opened: \(Words.ago(used))") }
        if let note = item.note { lines.append("Note: \(note)") }
        return lines.joined(separator: "\n")
    }

    /// The model's few sentences, from the facts.
    static func explain(_ facts: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let session = LanguageModelSession(model: .default, instructions: instructions)
            let answer = try await session.respond(to: "Explain this:\n" + facts)
            return answer.content.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        #endif
        throw Unavailable()
    }

    struct Unavailable: LocalizedError {
        var errorDescription: String? { "Apple Intelligence isn’t available on this Mac." }
    }
}
