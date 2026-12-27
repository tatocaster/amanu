using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using Amanu.Core.Processing;
using NAudio.Wave;

namespace Amanu.App;

/// <summary>
/// How GigaAM Multilingual v2 hears a track, as the macOS GeorgianGigaAMEngine
/// does it. The model sometimes returns nothing at all for a window full of
/// speech, while the same audio cut somewhere else transcribes fine. So pieces
/// are cut at pauses, and a piece that contains sound but yields too little
/// text is split and decoded again.
/// </summary>
internal static class PauseCutTranscriber
{
    private const int SampleRate = 16_000;
    private const int MinimumCutSamples = 8 * SampleRate;
    private const int MaximumPieceSamples = 15 * SampleRate;

    /// <summary>
    /// Below this a piece is taken as it is, because shorter halves give the
    /// model too little to work with.
    /// </summary>
    private const int MinimumSplitSamples = 3 * SampleRate;

    /// <summary>Speech that transcribed properly has more letters than this.</summary>
    private const double MinimumLettersPerSecond = 6;

    /// <summary>The macOS AudioLevel.speechThreshold. A piece that never reaches it is silent and not worth a second try.</summary>
    private const float SoundPeak = 0.01f;

    /// <summary>transcribe.cpp rejects anything shorter: there is not even one window of it to look at.</summary>
    private const int MinimumSamples = 320;

    private sealed class Piece(string path, long start, int length, bool hasSound)
    {
        public string Path { get; } = path;
        public long Start { get; } = start;
        public int Length { get; } = length;
        public string Text { get; set; } = "";
        public Piece[] Halves { get; set; } = [];

        public bool NeedsRetry => hasSound && Length >= MinimumSplitSamples
            && Letters(Text) < MinimumLettersPerSecond * Length / SampleRate;
    }

    /// <summary>
    /// Transcribes a 16 kHz mono 16-bit WAV, with its pieces written to
    /// <paramref name="directory"/>. <paramref name="decode"/> gets a batch of
    /// WAV paths and answers one text for each, in the same order. Every piece
    /// that needs another try goes into the next batch together, because each
    /// batch is a launch of the runtime and loads the whole model.
    /// </summary>
    public static async Task<IReadOnlyList<TranscriptSegment>> TranscribeAsync(
        string wave,
        string directory,
        Func<IReadOnlyList<string>, CancellationToken, Task<IReadOnlyList<string>>> decode,
        CancellationToken cancellationToken)
    {
        var written = 0;
        Piece Write(ReadOnlySpan<short> samples, long start, WaveFormat format)
        {
            var path = Path.Combine(directory, $"piece-{written++:00000}.wav");
            using (var writer = new WaveFileWriter(path, format)) writer.Write(MemoryMarshal.AsBytes(samples));
            return new Piece(path, start, samples.Length, HasSound(samples));
        }

        var pieces = Cut(wave, Write, cancellationToken);
        var batch = pieces;
        while (batch.Count > 0)
        {
            cancellationToken.ThrowIfCancellationRequested();
            var texts = await decode(batch.Select(piece => piece.Path).ToArray(), cancellationToken).ConfigureAwait(false);
            foreach (var (piece, text) in batch.Zip(texts)) piece.Text = text.Trim();
            var retries = batch.Where(piece => piece.NeedsRetry).ToArray();
            foreach (var piece in retries) piece.Halves = Split(piece, Write);
            batch = retries.SelectMany(piece => piece.Halves).ToArray();
        }
        return pieces.SelectMany(Settle).Select(piece => new TranscriptSegment(
            piece.Start * 1000 / SampleRate, (piece.Start + piece.Length) * 1000 / SampleRate, piece.Text, null)).ToArray();
    }

    private delegate Piece PieceWriter(ReadOnlySpan<short> samples, long start, WaveFormat format);

    /// <summary>
    /// The track in order and without gaps, each piece ending at the quietest
    /// point between 8 and 15 seconds into it. Read a piece at a time: a long
    /// meeting does not fit in memory comfortably.
    /// </summary>
    private static IReadOnlyList<Piece> Cut(string wave, PieceWriter write, CancellationToken cancellationToken)
    {
        using var reader = new WaveFileReader(wave);
        var total = reader.Length / sizeof(short);
        var buffer = new short[MaximumPieceSamples];
        var pieces = new List<Piece>();
        for (long start = 0; start < total;)
        {
            cancellationToken.ThrowIfCancellationRequested();
            var samples = buffer.AsSpan(0, (int)Math.Min(MaximumPieceSamples, total - start));
            reader.Position = start * sizeof(short);
            reader.ReadExactly(MemoryMarshal.AsBytes(samples));
            if (total - start > MaximumPieceSamples)
                samples = samples[..(MinimumCutSamples + PauseCutter.QuietestPoint(Floats(samples[MinimumCutSamples..])))];
            if (samples.Length >= MinimumSamples) pieces.Add(write(samples, start, reader.WaveFormat));
            start += samples.Length;
        }
        return pieces;
    }

    private static Piece[] Split(Piece piece, PieceWriter write)
    {
        using var reader = new WaveFileReader(piece.Path);
        var samples = new short[piece.Length];
        reader.ReadExactly(MemoryMarshal.AsBytes(samples.AsSpan()));
        var from = piece.Length * 3 / 10;
        var cut = from + PauseCutter.QuietestPoint(Floats(samples.AsSpan(from..(piece.Length * 7 / 10))));
        return
        [
            write(samples.AsSpan(..cut), piece.Start, reader.WaveFormat),
            write(samples.AsSpan(cut..), piece.Start + cut, reader.WaveFormat),
        ];
    }

    /// <summary>The pieces whose text stands: the halves only where they heard more than the whole did.</summary>
    private static IReadOnlyList<Piece> Settle(Piece piece)
    {
        var halves = piece.Halves.SelectMany(Settle).ToArray();
        if (halves.Sum(half => Letters(half.Text)) > Letters(piece.Text)) return halves;
        return piece.Text.Length > 0 ? [piece] : [];
    }

    private static int Letters(string text) => text.EnumerateRunes().Count(rune => Rune.IsLetter(rune) || Rune.IsNumber(rune));

    private static bool HasSound(ReadOnlySpan<short> samples)
    {
        foreach (var sample in samples)
            if (Math.Abs(sample / 32_768f) >= SoundPeak) return true;
        return false;
    }

    private static float[] Floats(ReadOnlySpan<short> samples)
    {
        var floats = new float[samples.Length];
        for (var index = 0; index < samples.Length; index++) floats[index] = samples[index] / 32_768f;
        return floats;
    }
}
