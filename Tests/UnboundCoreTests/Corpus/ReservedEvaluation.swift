import Testing

@Test @MainActor
func evaluateReservedCorpus() async throws {
    try await verifyDocuments(ReservedDocuments.make())
}
