import Foundation
import UnboundCore
import UnboundFixtures

extension Experiment {
    static func survey() async throws {
        // PDFKit and Core Graphics may write diagnostics even for valid input.
        // Leave only the result descriptor connected to the supervisor.
        let result = dup(STDOUT_FILENO)
        guard result >= 0, dup2(STDERR_FILENO, STDOUT_FILENO) >= 0 else { throw TrialError.setup }
        let output = FileHandle(fileDescriptor: result, closeOnDealloc: true)
        let record: String
        do {
            let bytes = try await Task.detached {
                var data = Data()
                while let chunk = try FileHandle.standardInput.read(upToCount: 65_536), !chunk.isEmpty {
                    guard chunk.count <= SourcePDF.byteLimit - data.count else { throw PDFReadError.tooLarge }
                    data.append(chunk)
                }
                return data
            }.value
            let owner = WindowSession(scope: .ordinary)
            defer { owner.close() }
            let sample = try await SurveyMetrics.measure(bytes, permit: owner.permit())
            record = sample.record
        } catch PDFReadError.passwordRequired {
            record = "password"
        } catch PDFReadError.tooLarge {
            record = "tooLarge"
        } catch PDFReadError.invalid {
            record = "invalid"
        }
        try output.write(contentsOf: Data((record + "\n").utf8))
    }
}

extension SurveyMetrics {
    fileprivate var record: String {
        var result = "ok pages \(pages)"
        for kind: PageWarning in [.graphics, .noText, .complexLayout, .tooDense, .restricted] {
            result += " \(kind.rawValue) \(warnings[kind, default: 0])"
        }
        for kind: ReadingBlock.Kind in [.title, .heading, .body, .listItem, .code] {
            result += " \(kind.rawValue) \(blocks[kind, default: 0])"
        }
        return result + " source \(source) mapped \(mapped) hyphens \(hyphens)"
            + " internalLinks \(internalLinks) externalLinks \(externalLinks) outline \(outline ? 1 : 0)"
            + " openUS \(openUS) firstUS \(firstUS) p95US \(p95US) totalUS \(totalUS)"
    }
}
