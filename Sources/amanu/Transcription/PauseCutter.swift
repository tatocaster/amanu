/// Finds where to cut a track so that the cut lands in a pause rather than in
/// the middle of a word.
enum PauseCutter {
    /// 200 ms at 16 kHz, moved in steps of 50 ms.
    private static let window = 3_200
    private static let step = 800
    /// Comparing loudness does not need every sample.
    private static let stride = 4

    /// The centre of the quietest window, as an index of the slice (not an
    /// offset from its start). The first window wins a tie, and a slice too
    /// short to hold one window answers with its midpoint.
    static func quietestPoint(in samples: ArraySlice<Float>) -> Int {
        guard samples.count >= window else { return samples.startIndex + samples.count / 2 }
        var best = samples.startIndex
        var bestEnergy = Float.infinity
        var start = samples.startIndex
        while start + window <= samples.endIndex {
            var energy: Float = 0
            for index in Swift.stride(from: start, to: start + window, by: stride) {
                energy += samples[index] * samples[index]
            }
            if energy < bestEnergy {
                bestEnergy = energy
                best = start
            }
            start += step
        }
        return best + window / 2
    }
}
