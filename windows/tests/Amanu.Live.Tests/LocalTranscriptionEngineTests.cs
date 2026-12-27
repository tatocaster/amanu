using System.IO;
using System.Net.Http;
using System.Text.Json;
using Amanu.App;
using Amanu.Core.Processing;
using NAudio.Wave;
using Xunit;

namespace Amanu.Live.Tests;

/// <summary>What the bundled command line program is asked for, and what its answers become.</summary>
public sealed class LocalTranscriptionEngineTests : IDisposable
{
    private readonly string root = Path.Combine(Path.GetTempPath(), "amanu-local-engine-" + Guid.NewGuid().ToString("N"));
    private readonly HttpClient http = new();
    private readonly List<IReadOnlyList<string>> calls = [];
    private readonly List<string[]> batches = [];

    public LocalTranscriptionEngineTests() => Directory.CreateDirectory(root);

    public void Dispose()
    {
        http.Dispose();
        Directory.Delete(root, true);
    }

    [Theory]
    [InlineData(null)]
    [InlineData("en")]
    public async Task GigaAM_is_asked_for_Georgian_whatever_the_meetings_are_mostly_in(string? pin)
    {
        await TranscribeAsync("georgian-gigaam", pin, Single(Wave("one", 4 * 16_000)));

        Assert.Equal("ka", Language(Assert.Single(calls)));
    }

    [Theory]
    [InlineData("georgian")]
    [InlineData("georgian-fc")]
    public async Task The_NeMo_models_are_given_no_language_because_they_refuse_any_other_than_their_own(string model)
    {
        await TranscribeAsync(model, "en", Single(Wave("one", 4 * 16_000)));

        Assert.Null(Language(Assert.Single(calls)));
    }

    [Fact]
    public async Task Whisper_is_still_given_the_meeting_language()
    {
        await TranscribeAsync("whisper", "en", Single(Wave("one", 4 * 16_000)));

        Assert.Equal("en", Language(Assert.Single(calls)));
    }

    [Fact]
    public async Task GigaAM_puts_each_track_on_the_sessions_timeline_under_its_own_side()
    {
        var audio = new SessionAudio(root, "t", Wave("mic", 4 * 16_000), Wave("system", 6 * 16_000), null, 500, 1_250);

        var document = await TranscribeAsync("georgian-gigaam", null, audio);

        Assert.Equal("georgian-gigaam", document.Engine);
        Assert.Equal(
            [(500L, 4_500L, "me"), (1_250L, 7_250L, "them")],
            document.Segments.Select(segment => (segment.StartMs, segment.EndMs, segment.Speaker!)));
    }

    [Theory]
    [InlineData(100, 1)]
    [InlineData(319, 1)]
    [InlineData(320, 2)]
    public async Task A_NeMo_tail_too_short_for_the_runtime_is_left_out(int tail, int pieces)
    {
        await TranscribeAsync("georgian", null, Single(Wave("one", 20 * 16_000 + tail)));

        Assert.Equal(pieces, Assert.Single(batches).Length);
    }

    [Fact]
    public async Task A_NeMo_track_with_nothing_long_enough_never_starts_the_runtime()
    {
        Assert.Empty((await TranscribeAsync("georgian", null, Single(Wave("one", 319)))).Segments);

        Assert.Empty(calls);
    }

    private static string? Language(IReadOnlyList<string> arguments)
    {
        var index = arguments.ToList().IndexOf("--language");
        return index < 0 ? null : arguments[index + 1];
    }

    private SessionAudio Single(string wave) => new(root, "t", null, null, wave, 0, 0);

    private string Wave(string name, int samples)
    {
        var path = Path.Combine(root, name + ".wav");
        using var writer = new WaveFileWriter(path, new WaveFormat(16_000, 16, 1));
        writer.WriteSamples(Enumerable.Repeat((short)6_000, samples).ToArray(), 0, samples);
        return path;
    }

    private async Task<TranscriptDocument> TranscribeAsync(string model, string? pin, SessionAudio audio)
    {
        var models = new ModelManager(root, http, root);
        Directory.CreateDirectory(models.ModelDirectory);
        Directory.CreateDirectory(Path.Combine(root, "local-runtime"));
        await File.WriteAllBytesAsync(Path.Combine(root, "local-runtime", "transcribe-cli.exe"), []);
        await File.WriteAllBytesAsync(models.ModelPath(model), []);
        return await new LocalTranscriptionEngine(models, model, pin, "cpu", Answer).TranscribeAsync(audio, CancellationToken.None);
    }

    /// <summary>The CLI's own shape of answer, with enough letters that nothing is decoded twice.</summary>
    private async Task<string> Answer(string cli, IReadOnlyList<string> arguments, CancellationToken cancellationToken)
    {
        calls.Add(arguments);
        var files = await File.ReadAllLinesAsync(arguments[arguments.ToList().IndexOf("--batch") + 1], cancellationToken);
        batches.Add(files);
        return string.Join('\n', files.Select(file => JsonSerializer.Serialize(new { file, text = new string('ა', 200) }))
            .Prepend("""{"type":"batch_header","load_ms":1.0}"""));
    }
}
