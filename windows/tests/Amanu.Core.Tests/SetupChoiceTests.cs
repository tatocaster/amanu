using Amanu.Core.Configuration;

namespace Amanu.Core.Tests;

public sealed class SetupChoiceTests
{
    [Theory]
    [InlineData(false, false, false, "auto")]
    [InlineData(true, false, true, "openai")]
    [InlineData(false, true, true, "whisper")]
    [InlineData(true, true, true, "auto")]
    public void Switches_are_written_in_the_engine_vocabulary(bool cloud, bool local, bool enabled, string engine)
    {
        var choice = new SetupChoice(cloud, local, "openai", "whisper");
        Assert.Equal(enabled, choice.Enabled);
        Assert.Equal(engine, choice.Engine);
    }

    [Theory]
    [InlineData(true, "assemblyai", true, false)]
    [InlineData(true, "georgian", false, true)]
    [InlineData(true, "georgian-gigaam", false, true)]
    [InlineData(true, "gigaam", false, true)]
    [InlineData(true, "auto", true, true)]
    [InlineData(true, "something-else", true, true)]
    [InlineData(false, "auto", false, false)]
    public void Stored_engine_restores_the_same_switches(bool enabled, string engine, bool cloud, bool local)
    {
        var choice = SetupChoice.Read(enabled, engine, "assemblyai", "parakeet");
        Assert.Equal(cloud, choice.Cloud);
        Assert.Equal(local, choice.Local);
    }

    [Theory]
    [InlineData("georgian")]
    [InlineData("georgian-gigaam")]
    public void A_named_engine_is_also_the_card_that_is_selected(string engine)
    {
        var choice = SetupChoice.Read(true, engine, "openai", "parakeet");
        Assert.Equal(engine, choice.LocalEngine);
        Assert.Equal("openai", choice.Provider);
    }

    [Fact]
    public void A_retired_engine_selects_the_local_fallback_card()
    {
        var choice = SetupChoice.Read(true, "gigaam", "openai", "whisper");
        Assert.Equal("whisper", choice.LocalEngine);
        Assert.Equal("whisper", choice.Engine);
    }

    [Fact]
    public void A_sideloaded_engine_in_config_reads_as_auto_in_setup()
    {
        Assert.Equal("georgian-gigaam", SetupChoice.Read(true, "auto", "openai", "nonsense").LocalEngine);
        var choice = SetupChoice.Read(true, "georgian-fc", "openai", "parakeet");
        Assert.Equal("parakeet", choice.LocalEngine);
        Assert.Equal("auto", choice.Engine);
    }
}
