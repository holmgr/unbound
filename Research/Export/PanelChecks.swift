import Foundation

// No NSApplication or panel. Verify the destination restriction using URL values only.
@main
enum PanelChecks {
    static func main() {
        let path = "file:///synthetic/Copy.pdf"
        guard let reserved = URL(string: path) else { exit(1) }
        let choice = FixtureSelection(reserved: reserved)
        guard choice.matches(reserved) else { exit(1) }
        for other in [
            "file:///synthetic/", "file:///synthetic/copy.PDF", "file:///synthetic/Other.pdf",
            "file:///elsewhere/Copy.pdf", "file://host/synthetic/Copy.pdf", path + "?other",
        ] {
            guard let url = URL(string: other), !choice.matches(url) else { exit(1) }
        }
    }
}
