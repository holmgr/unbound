import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(arguments: [1, 200, 513, 4000, 65_536, 1_701_217])
func privateSessionProtocolDeliversBodyWithBoundedDemandAndNoSensitiveRequestURL(size: Int) async throws {
    let source = try PublisherURL("https://manuals.example.com/current?id=opaque")
    let data = Data(repeating: 47, count: size)
    let server = try await LocalPublisher.start([
        .init(200, headers: ["Cache-Control": "no-store"], body: data)
    ])
    defer { server.stop() }
    let client = PublisherHTTP()
    let load = BoundLoad(
        source: source, request: client.request(source.url, conditions: [:]),
        socket: try await server.socket(for: source), permit: SessionPermit(), timeout: 2, limit: data.count)
    let config = client.configuration(automatic: false)
    let request = try load.configure(config)
    #expect(request.url?.scheme == "unbound-transfer" && request.url?.query == nil)
    #expect(request.allHTTPHeaderFields?.isEmpty != false && request.httpBody == nil)
    let delegate = HopDelegate()
    let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    let task = session.dataTask(with: request)
    defer {
        load.stop()
        delegate.stop()
        session.invalidateAndCancel()
    }
    let deadline = Task {
        try await Task.sleep(for: .seconds(5))
        load.stop()
        task.cancel()
    }
    defer { deadline.cancel() }
    task.resume()
    var bytes = Data()
    var headers = 0
    var first = true
    for try await part in delegate.stream {
        switch part {
        case .headers(let header):
            headers += 1
            #expect(header.statusCode == 200 && header.url == request.url)
            #expect(header.value(forHTTPHeaderField: "Cache-Control") == "no-store")
        case .chunk(let chunk):
            #expect(!chunk.bytes.isEmpty && chunk.bytes.count <= 65_536 && headers == 1)
            if first {
                first = false
                try await Task.sleep(for: .milliseconds(50))
                #expect(!load.completed)
            }
            bytes.append(chunk.bytes)
            load.consumed(chunk.bytes.count)
        }
    }
    let exact = bytes == data
    #expect(headers == 1 && exact && load.completed && load.failure == nil)
    #expect(server.requests.count == 1)
}

@Test func cancellingWhileTheConsumerOwnsTheOnlyChunkCannotStrandTheProducer() async throws {
    let source = try PublisherURL("https://manuals.example.com/current")
    let bytes = Data(repeating: 32, count: 200_000)
    let server = try await LocalPublisher.start([.init(200, body: bytes)])
    defer { server.stop() }
    let client = PublisherHTTP()
    var load: BoundLoad? = BoundLoad(
        source: source, request: client.request(source.url, conditions: [:]),
        socket: try await server.socket(for: source), permit: SessionPermit(), timeout: 2, limit: bytes.count)
    weak var released: BoundLoad?
    released = load
    let config = client.configuration(automatic: false)
    do {
        let active = try #require(load)
        let request = try active.configure(config)
        let delegate = HopDelegate()
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        let task = session.dataTask(with: request)
        let deadline = Task {
            try await Task.sleep(for: .seconds(5))
            active.stop()
            task.cancel()
        }
        defer {
            deadline.cancel()
            session.invalidateAndCancel()
        }
        task.resume()
        var received = false
        for try await part in delegate.stream {
            if case .chunk = part {
                received = true
                active.stop()
                active.stop()
                task.cancel()
                delegate.stop()
                break
            }
        }
        #expect(received && !active.completed)
    }
    load = nil
    for _ in 0..<100 where released != nil { try await Task.sleep(for: .milliseconds(10)) }
    #expect(released == nil)
}
