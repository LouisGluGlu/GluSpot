using GluSpot.Core.Playback;

namespace GluSpot.Core.Tests;

public class SmoothClockTests
{
    [Fact]
    public void Runs_between_reports_and_never_steps_back_for_jitter()
    {
        var c = new SmoothClock();
        Assert.Equal(1000, c.Read(1000, 0, true));
        // The report is stuck at 1000 for 80 ms: the clock still runs.
        Assert.True(c.Read(1000, 40, true) > 1030);
        var a = c.Read(1000, 80, true);
        // A report a little behind does not pull it back.
        var b = c.Read(1050, 100, true);
        Assert.True(b >= a);
    }

    [Fact]
    public void Seeks_jump()
    {
        var c = new SmoothClock();
        c.Read(1000, 0, true);
        Assert.Equal(30_000, c.Read(30_000, 16, true));
        Assert.Equal(500, c.Read(500, 32, true));
    }

    [Fact]
    public void Paused_follows_the_report()
    {
        var c = new SmoothClock();
        c.Read(1000, 0, true);
        Assert.Equal(1000, c.Read(1000, 500, false));
    }
}
