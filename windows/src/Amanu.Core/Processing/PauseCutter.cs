namespace Amanu.Core.Processing;

/// <summary>
/// Finds where to cut a track so that the cut lands in a pause rather than in
/// the middle of a word. The numbers are the macOS PauseCutter's.
/// </summary>
public static class PauseCutter
{
    /// <summary>200 ms at 16 kHz, moved in steps of 50 ms.</summary>
    private const int Window = 3_200;
    private const int Step = 800;

    /// <summary>Comparing loudness does not need every sample.</summary>
    private const int Stride = 4;

    /// <summary>
    /// The centre of the quietest window, as an offset in the span. The first
    /// window wins a tie, and audio too short to hold one window answers with
    /// its midpoint.
    /// </summary>
    public static int QuietestPoint(ReadOnlySpan<float> samples)
    {
        if (samples.Length < Window) return samples.Length / 2;
        var best = 0;
        var bestEnergy = float.PositiveInfinity;
        for (var start = 0; start + Window <= samples.Length; start += Step)
        {
            var energy = 0f;
            for (var index = start; index < start + Window; index += Stride) energy += samples[index] * samples[index];
            if (energy >= bestEnergy) continue;
            bestEnergy = energy;
            best = start;
        }
        return best + Window / 2;
    }
}
