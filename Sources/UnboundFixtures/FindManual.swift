import Foundation

/// A synthetic diagram with no text layer, with or without a searchable opening page.
public enum FindManual {
    public static func pdf(withText: Bool, sentinel: UUID? = nil) -> Data {
        var diagram = ProofPage()
        diagram.content = "0.2 0.4 0.6 rg 72 310 468 230 re f\n"
        var introduction = ProofPage()
        introduction.line("Coastal survey", y: 680, size: 26, face: .heading)
        introduction.line("The diagram is on the next page.", y: 548)
        if let sentinel { introduction.line(sentinel.uuidString, y: 500) }
        return SyntheticPDF.render([withText ? introduction : diagram, diagram], title: "Coastal survey")
    }
}
