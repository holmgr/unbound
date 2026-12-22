import Foundation
import Network
import Security

/// One immutable answer set per hop. Only numeric endpoints reach socket creation.
/// The HTTPS origin remains the identity used for TLS and the HTTP authority.
struct PublisherEndpoints: Sendable {
    let name: String
    let destinations: [NWEndpoint]

    fileprivate init(source: PublisherURL, answers: [String]) throws {
        try source.validate(resolved: answers)
        guard let port = NWEndpoint.Port(rawValue: UInt16(source.url.port ?? 443))
        else { throw LinkFailure.invalidLink }
        var unique = Set<NWEndpoint>()
        var list: [NWEndpoint] = []
        for address in answers {
            let host: NWEndpoint.Host
            if let ipv4 = IPv4Address(address) {
                host = .ipv4(ipv4)
            } else if let ipv6 = IPv6Address(address) {
                host = .ipv6(ipv6)
            } else {
                throw LinkFailure.nonpublic
            }
            let target = NWEndpoint.hostPort(host: host, port: port)
            if unique.insert(target).inserted { list.append(target) }
        }
        name = source.host
        destinations = list
    }

    func parameters(automatic: Bool) -> NWParameters {
        Self.parameters(serverName: name, automatic: automatic)
    }

    static func parameters(serverName: String, automatic: Bool) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let security = tls.securityProtocolOptions
        sec_protocol_options_set_tls_server_name(security, serverName)
        sec_protocol_options_set_min_tls_protocol_version(security, .TLSv12)
        sec_protocol_options_add_tls_application_protocol(security, "http/1.1")
        let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        parameters.preferNoProxies = true
        parameters.prohibitExpensivePaths = automatic
        parameters.prohibitConstrainedPaths = automatic
        return parameters
    }
}

extension PublicRoute {
    func endpoints(for source: PublisherURL, permit: SessionPermit) async throws -> PublisherEndpoints {
        try Task.checkCancellation()
        try permit.check()
        let answers = try await resolve(source.host, permit)
        try permit.check()
        try Task.checkCancellation()
        return try PublisherEndpoints(source: source, answers: answers)
    }
}
