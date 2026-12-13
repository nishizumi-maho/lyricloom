using System.Linq;
using MusicBeePlugin;
using Xunit;

namespace StarryKaraoke.Tests
{
    public class LineSyncedStyleTests
    {
        // Sample lines are made up for the tests.
        private const string Plain = "[00:01.00]first line here\n[00:05.00]second line\n[00:09.00]\n[00:12.50]last one\n";
        private const string Words = "[00:02.00]<00:02.00>hello <00:03.00>quiet <00:04.00>night<00:05.00>\n[00:08.00]next\n";

        private static System.Collections.Generic.List<KaraokeLine> Build(string lrc, LineSyncedStyle style) =>
            Timeline.Build(Lrc.Parse(lrc), 60000, JapaneseMode.RomajiOnly, null, style);

        [Fact]
        public void Whole_line_lights_every_character_at_the_line_start()
        {
            var line = Build(Plain, LineSyncedStyle.WholeLine)[0];
            Assert.Equal(0, line.Main.LitChars(999));
            Assert.Equal(line.Main.Text.Length, line.Main.LitChars(1001));
        }

        [Fact]
        public void Karaoke_sweep_is_still_the_default_and_lights_gradually()
        {
            var line = Timeline.Build(Lrc.Parse(Plain), 60000, JapaneseMode.RomajiOnly, null)[0];
            var lit = line.Main.LitChars(1400);
            Assert.True(lit < line.Main.Text.Length, "the default must keep the estimated sweep");
        }

        [Fact]
        public void Whole_line_ends_inside_its_own_slot()
        {
            var lines = Build(Plain, LineSyncedStyle.WholeLine);
            foreach (var l in lines.Where(l => !l.IsBreak))
            {
                Assert.True(l.EndMs > l.StartMs, $"line at {l.StartMs} must end after it starts");
                Assert.True(l.EndMs < l.NextMs, $"line at {l.StartMs} must end before the next line");
            }
        }

        [Fact]
        public void Whole_line_end_stays_between_close_lines()
        {
            Assert.InRange(Timeline.WholeLineEnd(1000, 1050), 1000.0001, 1049.9999);
            Assert.InRange(Timeline.WholeLineEnd(1000, 1001), 1000.0001, 1000.9999);
        }

        [Fact]
        public void Word_timed_lines_ignore_the_style()
        {
            var sweep = Build(Words, LineSyncedStyle.KaraokeSweep)[0];
            var whole = Build(Words, LineSyncedStyle.WholeLine)[0];
            Assert.Equal(sweep.EndMs, whole.EndMs);
            Assert.Equal(sweep.Main.CharEndMs, whole.Main.CharEndMs);
        }

        [Fact]
        public void Whole_line_applies_to_romaji_too()
        {
            string Fake(string s) => "hoshi zora";
            var line = Timeline.Build(Lrc.Parse("[00:01.00]ほしぞら\n[00:06.00]x\n"), 9000, JapaneseMode.JapaneseAndRomaji, Fake,
                                      LineSyncedStyle.WholeLine)[0];
            Assert.Equal(line.Main.Text.Length, line.Main.LitChars(1001));
            Assert.Equal(line.Sub.Text.Length, line.Sub.LitChars(1001));
        }
    }

    public class DisplaySleepPolicyTests
    {
        [Theory]
        [InlineData(false, false, true, true, DisplaySleepPolicy.None)]
        [InlineData(false, true, true, true, DisplaySleepPolicy.DisplayRequired)]
        [InlineData(true, false, true, true, DisplaySleepPolicy.SystemRequired | DisplaySleepPolicy.DisplayRequired)]
        [InlineData(true, true, true, true, DisplaySleepPolicy.SystemRequired | DisplaySleepPolicy.DisplayRequired)]
        // paused or stopped: power management goes back to Windows
        [InlineData(false, true, false, true, DisplaySleepPolicy.None)]
        [InlineData(true, false, false, true, DisplaySleepPolicy.None)]
        // hidden, minimised or covered window
        [InlineData(false, true, true, false, DisplaySleepPolicy.None)]
        [InlineData(true, true, true, false, DisplaySleepPolicy.None)]
        public void Flags_follow_the_settings_and_the_playback_state(bool party, bool prevent, bool playing, bool drawing,
                                                                     uint expected)
        {
            Assert.Equal(expected, DisplaySleepPolicy.Flags(party, prevent, playing, drawing));
        }

        [Fact]
        public void Execution_state_is_continuous_so_none_clears_the_request()
        {
            Assert.Equal(0x80000000u, DisplaySleepPolicy.ExecutionState(DisplaySleepPolicy.None));
            Assert.Equal(0x80000002u, DisplaySleepPolicy.ExecutionState(DisplaySleepPolicy.DisplayRequired));
        }
    }
}
