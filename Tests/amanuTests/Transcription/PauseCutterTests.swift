import Testing
@testable import amanu

struct PauseCutterTests {
    @Test("The quietest point falls inside a pause")
    func findsPause() {
        let samples = tone(seconds: 10, silentFrom: 96_000, to: 100_800)

        let point = PauseCutter.quietestPoint(in: samples[...])

        #expect(point >= 96_000 && point <= 100_800)
    }

    @Test("The index belongs to the slice's own index space")
    func sliceIndexIsAbsolute() {
        let samples = tone(seconds: 10, silentFrom: 96_000, to: 100_800)

        let point = PauseCutter.quietestPoint(in: samples[40_123...])

        #expect(point >= 96_000 && point <= 100_800)
    }

    @Test("A slice shorter than the window answers with its midpoint")
    func shortSliceReturnsMidpoint() {
        let samples = [Float](repeating: 0.2, count: 10_000)

        #expect(PauseCutter.quietestPoint(in: samples[1_000..<3_000]) == 2_000)
    }

    private func tone(seconds: Int, silentFrom: Int, to silentTo: Int) -> [Float] {
        var samples = [Float](repeating: 0.2, count: seconds * 16_000)
        for index in silentFrom..<silentTo { samples[index] = 0 }
        return samples
    }
}
