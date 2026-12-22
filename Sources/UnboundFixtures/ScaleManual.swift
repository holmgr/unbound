import Foundation

public enum ScaleManual {
    public static func text() -> Data {
        let pages = (1...300).map { station in
            var page = ProofPage()
            page.line("COASTAL OBSERVATIONS", y: 752, size: 9, face: .heading)
            page.line("Station \(station)", y: 689, size: 25, face: .heading)
            for section in 0..<7 {
                let observation = (station - 1) * 7 + section + 1
                page.paragraph(
                    [
                        "Record \(observation). The orange buoys point toward open water. Check",
                        "the reading against the marks on the pier, then write down the time.",
                        "Include any uncertainty in a short note beside the measurement.",
                    ], y: 637 - section * 82)
            }
            page.line(String(station), y: 40, x: 300, size: 10)
            return page
        }
        return SyntheticPDF.render(pages, title: "Coastal Observations")
    }

    public static func illustrated(sentinel: UUID? = nil) -> Data {
        let pages = (1...32).map { index in
            var page = ProofPage()
            page.line("Chart \(index)", y: 665, size: 24, face: .heading)
            page.line("Observed height in centimeters, measured every hour.", y: 625)
            page.line("Darker bars indicate the readings at six-hour intervals.", y: 90, face: .italic)
            if let sentinel { page.line(sentinel.uuidString, y: 58, size: 11, face: .code) }
            return page
        }
        return SyntheticPDF.render(
            pages, title: sentinel?.uuidString ?? "Tidal Atlas", charts: true, sentinel: sentinel)
    }
}

enum Chart {
    static let size = 1024 * 1067 * 3

    static func append(to data: inout Data, page: Int) {
        data.append(
            contentsOf: """
                << /Type /XObject /Subtype /Image /Width 1024 /Height 1067
                /ColorSpace /DeviceRGB /BitsPerComponent 8 /Length \(size) >>
                stream

                """.utf8)
        let background = [UInt8](repeating: 248, count: 1024 * 3)
        for bar in 0..<24 {
            var line = background
            let sample = 460 + Int(357 * sin(Double(page) * 0.19 + Double(bar) * 0.51))
            for x in 0..<sample {
                line[3 * x] = 38
                line[3 * x + 1] = bar.isMultiple(of: 6) ? 58 : 119
                line[3 * x + 2] = bar.isMultiple(of: 6) ? 92 : 156
            }
            let ink = Data(line)
            let space = Data(background)
            for row in 0..<44 { data.append(row < 32 ? ink : space) }
        }
        data.append(Data(repeating: 248, count: (1067 - 24 * 44) * 1024 * 3))
        data.append(contentsOf: "\nendstream\nendobj\n".utf8)
    }
}
