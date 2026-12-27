using Amanu.Core.Processing;

namespace Amanu.Core.Tests;

public sealed class PauseCutterTests
{
    [Fact]
    public void The_quietest_point_falls_inside_a_pause()
    {
        var samples = Tone(10, silentFrom: 96_000, silentTo: 100_800);

        Assert.InRange(PauseCutter.QuietestPoint(samples), 96_000, 100_800);
    }

    [Fact]
    public void The_point_is_an_offset_in_the_span_it_was_given()
    {
        var samples = Tone(10, silentFrom: 96_000, silentTo: 100_800);

        Assert.InRange(PauseCutter.QuietestPoint(samples.AsSpan(40_000)), 56_000, 60_800);
    }

    [Fact]
    public void The_first_of_two_equal_pauses_wins()
    {
        var samples = Tone(10, silentFrom: 32_000, silentTo: 40_000);
        samples.AsSpan(80_000, 8_000).Clear();

        Assert.InRange(PauseCutter.QuietestPoint(samples), 32_000, 40_000);
    }

    [Fact]
    public void Audio_shorter_than_the_window_answers_with_its_midpoint()
    {
        Assert.Equal(1_000, PauseCutter.QuietestPoint(Tone(1).AsSpan(1_000, 2_000)));
    }

    private static float[] Tone(int seconds, int silentFrom = 0, int silentTo = 0)
    {
        var samples = new float[seconds * 16_000];
        Array.Fill(samples, 0.2f);
        samples.AsSpan(silentFrom, silentTo - silentFrom).Clear();
        return samples;
    }
}
