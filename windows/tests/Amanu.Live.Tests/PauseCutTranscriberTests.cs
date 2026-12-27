using System.IO;
using Amanu.App;
using Amanu.Core.Processing;
using NAudio.Wave;
using Xunit;

namespace Amanu.Live.Tests;

/// <summary>The same cases as the macOS GeorgianGigaAMEngineTests, plus what a batch of files adds.</summary>
public sealed class PauseCutTranscriberTests : IDisposable
{
    private const int Rate = 16_000;
    private readonly string root = Path.Combine(Path.GetTempPath(), "amanu-pause-cut-" + Guid.NewGuid().ToString("N"));
    private readonly List<short[][]> batches = [];

    public PauseCutTranscriberTests() => Directory.CreateDirectory(root);

    public void Dispose() => Directory.Delete(root, true);

    [Fact]
    public async Task Long_audio_is_cut_in_its_pauses_and_every_sample_is_decoded_once()
    {
        // Pauses at 10 s and 22 s; the ramp makes every stretch of audio different.
        var track = Track(40, index => index / Rate is 10 or 22 ? (short)0 : (short)(3_000 + index % 5_000));

        var segments = await RunAsync(track, Dense);

        var pieces = Assert.Single(batches);
        Assert.Equal(track, pieces.SelectMany(piece => piece));
        Assert.InRange(segments[0].EndMs, 10_000, 11_000);
        Assert.InRange(segments[1].EndMs, 22_000, 23_000);
        Assert.Equal(segments.Skip(1).Select(segment => segment.StartMs), segments.SkipLast(1).Select(segment => segment.EndMs));
        Assert.Equal(0, segments[0].StartMs);
        Assert.Equal(40_000, segments[^1].EndMs);
        Assert.All(pieces, piece => Assert.InRange(piece.Length, 1, 15 * Rate));
    }

    [Theory]
    [InlineData(3)]
    [InlineData(15)]
    public async Task Audio_of_fifteen_seconds_or_less_is_one_piece(int seconds)
    {
        var segment = Assert.Single(await RunAsync(Loud(seconds), Dense));

        Assert.Equal((0L, seconds * 1000L), (segment.StartMs, segment.EndMs));
        Assert.Single(Assert.Single(batches));
    }

    [Fact]
    public async Task A_loud_piece_that_comes_back_blank_is_split_and_both_halves_are_kept()
    {
        var segments = await RunAsync(Loud(12), piece => piece.Length == 12 * Rate ? "" : Dense(piece));

        Assert.Equal(2, segments.Count);
        Assert.Equal(0, segments[0].StartMs);
        Assert.Equal(segments[0].EndMs, segments[1].StartMs);
        Assert.Equal(12_000, segments[1].EndMs);
        Assert.InRange(segments[0].EndMs, 3_600, 8_400);
    }

    [Fact]
    public async Task Blank_halves_are_split_again_but_nothing_under_three_seconds_is()
    {
        Assert.Empty(await RunAsync(Loud(15), _ => ""));

        Assert.True(batches.Count > 2);
        // Every piece that was split is made up exactly of two pieces of the next batch.
        for (var level = 0; level < batches.Count; level++)
        {
            var split = batches[level].Where(piece => piece.Length >= 3 * Rate).ToArray();
            var next = level + 1 < batches.Count ? batches[level + 1] : [];
            Assert.Equal(split.Length * 2, next.Length);
            Assert.Equal(split.Sum(piece => piece.Length), next.Sum(piece => piece.Length));
        }
    }

    [Fact]
    public async Task Halves_with_no_more_letters_than_the_whole_leave_the_whole_pieces_text()
    {
        var segment = Assert.Single(await RunAsync(Loud(4), piece => piece.Length == 4 * Rate ? "აბ" : "ა"));

        Assert.Equal("აბ", segment.Text);
        Assert.Equal((0L, 4_000L), (segment.StartMs, segment.EndMs));
    }

    [Theory]
    [InlineData(327, false)]
    [InlineData(328, true)]
    [InlineData(-328, true)]
    public async Task A_silent_track_costs_one_decode_per_piece_and_a_peak_of_a_hundredth_is_not_silence(short peak, bool retried)
    {
        Assert.Empty(await RunAsync(Track(4, _ => peak), _ => ""));

        Assert.Equal(retried ? 2 : 1, batches.Count);
    }

    [Theory]
    [InlineData(60, 1)]
    [InlineData(59, 2)]
    public async Task Six_letters_a_second_is_enough_and_fewer_is_not(int letters, int expectedBatches)
    {
        await RunAsync(Loud(10), piece => piece.Length == 10 * Rate ? new string('ა', letters) + " ., !" : Dense(piece));

        Assert.Equal(expectedBatches, batches.Count);
    }

    [Fact]
    public async Task Every_piece_that_needs_a_retry_goes_into_one_batch()
    {
        // Each launch of the runtime loads the whole model, so pieces are not retried one by one.
        var first = true;
        await RunAsync(Loud(60), piece => first ? "" : Dense(piece), () => first = false);

        Assert.Equal(2, batches.Count);
        Assert.True(batches[0].Length >= 4);
        Assert.Equal(batches[0].Length * 2, batches[1].Length);
    }

    [Theory]
    [InlineData(0)]
    [InlineData(319)]
    public async Task A_track_with_nothing_to_hear_never_starts_the_runtime(int samples)
    {
        Assert.Empty(await RunAsync(new short[samples], Dense));

        Assert.Empty(batches);
    }

    [Fact]
    public async Task A_runtime_failure_passes_through()
    {
        var failure = new ProcessingFailure(FailureKind.Recording, "no");

        Assert.Same(failure, await Assert.ThrowsAsync<ProcessingFailure>(() => RunAsync(Loud(4), _ => throw failure)));
    }

    [Fact]
    public async Task Cancelling_stops_before_the_retry()
    {
        using var cancellation = new CancellationTokenSource();

        await Assert.ThrowsAnyAsync<OperationCanceledException>(
            () => RunAsync(Loud(12), _ => "", cancellation.Cancel, cancellation.Token));

        Assert.Single(batches);
    }

    [Fact]
    public void A_piece_without_an_answer_fails_the_transcription()
    {
        const string output = """
            {"type":"batch_header","load_ms":12.0}
            {"file":"C:\\temp\\piece-00000.wav","text":"გამარჯობა","mel_ms":1.0}
            """;

        Assert.Equal(["გამარჯობა"], LocalTranscriptionEngine.TextPerPiece(output, [@"C:\temp\piece-00000.wav"]));
        var failure = Assert.Throws<ProcessingFailure>(() =>
            LocalTranscriptionEngine.TextPerPiece(output, [@"C:\temp\piece-00000.wav", @"C:\temp\piece-00001.wav"]));
        Assert.Equal(FailureKind.Recording, failure.Kind);
    }

    /// <summary>Exactly enough letters not to be decoded again.</summary>
    private static string Dense(short[] piece) => new('ა', (int)Math.Ceiling(piece.Length * 6.0 / Rate));

    private static short[] Track(int seconds, Func<int, short> sample) =>
        Enumerable.Range(0, seconds * Rate).Select(sample).ToArray();

    private static short[] Loud(int seconds) => Track(seconds, _ => 6_000);

    private async Task<IReadOnlyList<TranscriptSegment>> RunAsync(
        short[] track, Func<short[], string> answer, Action? afterBatch = null, CancellationToken cancellationToken = default)
    {
        var wave = Path.Combine(root, "input.wav");
        using (var writer = new WaveFileWriter(wave, new WaveFormat(Rate, 16, 1))) writer.WriteSamples(track, 0, track.Length);
        return await PauseCutTranscriber.TranscribeAsync(wave, root, (paths, _) =>
        {
            var pieces = paths.Select(Read).ToArray();
            batches.Add(pieces);
            IReadOnlyList<string> answers = pieces.Select(answer).ToArray();
            afterBatch?.Invoke();
            return Task.FromResult(answers);
        }, cancellationToken);
    }

    private static short[] Read(string path)
    {
        using var reader = new WaveFileReader(path);
        var bytes = new byte[reader.Length];
        reader.ReadExactly(bytes);
        var samples = new short[bytes.Length / 2];
        Buffer.BlockCopy(bytes, 0, samples, 0, bytes.Length);
        return samples;
    }
}
