import Foundation

/// A deterministic PDF 1.4 fixture writer. Only accepts synthetic, known-layout input from this target.
struct ProofPage {
    enum Face: Int {
        case serif = 1
        case heading, code, italic, bold
    }

    var content = ""

    mutating func line(_ value: String, y: Int, x: Int = 72, size: Int = 14, face: Face = .serif) {
        precondition(value.utf8.allSatisfy { (32...126).contains($0) })
        let escaped = value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "(", with: "\\(")
            .replacingOccurrences(of: ")", with: "\\)")
        content += "BT /F\(face.rawValue) \(size) Tf \(x) \(y) Td (\(escaped)) Tj ET\n"
    }

    mutating func paragraph(_ lines: [String], y: Int, face: Face = .serif) {
        for (index, line) in lines.enumerated() {
            self.line(line, y: y - 21 * index, face: face)
        }
    }
}

enum SyntheticPDF {
    static func render(_ pages: [ProofPage], title: String = "A Field Guide to Tides") -> Data {
        precondition(!pages.isEmpty)
        let kids = pages.indices.map { "\(8 + 2 * $0) 0 R" }.joined(separator: " ")
        var objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Count \(pages.count) /Kids [\(kids)] >>",
        ]
        let families = ["Times-Roman", "Helvetica-Bold", "Courier", "Times-Italic", "Times-Bold"]
        for family in families {
            objects.append(
                "<< /Type /Font /Subtype /Type1 /BaseFont /\(family) /Encoding /WinAnsiEncoding >>")
        }
        let fonts = families.indices.map { "/F\($0 + 1) \($0 + 3) 0 R" }.joined(separator: " ")
        for page in pages {
            let streamID = objects.count + 2
            objects.append(
                """
                << /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792]
                /Resources << /Font << \(fonts) >> >> /Contents \(streamID) 0 R >>
                """)
            objects.append("<< /Length \(page.content.utf8.count) >>\nstream\n\(page.content)endstream")
        }
        objects.append("<< /Title (\(title)) /Author (Unbound Fixtures) >>")

        var result = Data("%PDF-1.4\n".utf8)
        var xref = "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for (index, object) in objects.enumerated() {
            xref += String(format: "%010d 00000 n \n", result.count)
            result.append(contentsOf: "\(index + 1) 0 obj\n\(object)\nendobj\n".utf8)
        }
        let offset = result.count
        result.append(contentsOf: xref.utf8)
        result.append(
            contentsOf: """
                trailer
                << /Size \(objects.count + 1) /Root 1 0 R /Info \(objects.count) 0 R >>
                startxref
                \(offset)
                %%EOF

                """.utf8)
        return result
    }
}
