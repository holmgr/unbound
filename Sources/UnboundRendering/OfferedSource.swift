import Foundation
import UniformTypeIdentifiers

enum OfferedSource: Sendable {
    case file(URL)
    case address(String)

    @MainActor static func readDrop(
        from item: NSItemProvider, expectsFile: Bool, reply: @escaping @Sendable (OfferedSource?) -> Void
    ) -> Progress {
        // A text-first source can offer a derived URL even for multiple
        // lines. A browser link can instead lead with its URL and supply
        // a human-readable title as the lower-fidelity text.
        if !expectsFile, let primary = item.registeredTypeIdentifiers.first,
            UTType(primary)?.conforms(to: .plainText) == true
        {
            return readAddress(from: item, reply: reply)
        }
        return item.loadObject(ofClass: URL.self) { url, _ in
            guard let url, url.isFileURL == expectsFile else { return reply(nil) }
            reply(expectsFile ? .file(url) : .address(url.absoluteString))
        }
    }

    @MainActor static func readPaste(
        from item: NSItemProvider, reply: @escaping @Sendable (OfferedSource?) -> Void
    ) -> Progress {
        // AppKit can infer public.url from plain text, even when the
        // original contains multiple lines. Validate the literal input.
        if !item.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            return item.loadObject(ofClass: URL.self) { url, _ in
                guard let url, !url.isFileURL else { return reply(nil) }
                reply(.address(url.absoluteString))
            }
        }
        return readAddress(from: item, reply: reply)
    }

    @MainActor private static func readAddress(
        from item: NSItemProvider, reply: @escaping @Sendable (OfferedSource?) -> Void
    ) -> Progress {
        return item.loadObject(ofClass: String.self) { value, _ in
            guard let value, value.utf8.prefix(16_385).count <= 16_384 else { return reply(nil) }
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            let prefix = text.prefix(8).lowercased()
            guard prefix == "https://" || prefix.hasPrefix("http://"),
                text.rangeOfCharacter(from: .newlines) == nil
            else { return reply(nil) }
            reply(.address(text))
        }
    }
}
