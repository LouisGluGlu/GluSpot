namespace GluSpot.Core.Playback;

/// <summary>A song position that moves smoothly between the player's coarse, jittery reports (the Mac reads a
/// continuous clock): it runs on its own between reports, eases out small drift, never steps back for jitter, and
/// jumps only for a real seek or stall.</summary>
public sealed class SmoothClock
{
    /// <summary>Further apart than this, the report wins outright (a seek, a stall, a new song).</summary>
    public const double JumpMs = 250;

    private double _anchorPos, _anchorAt, _last;
    private bool _started;

    /// <summary>The position in ms at <paramref name="nowMs"/> (any steady clock), from the player's report.</summary>
    public double Read(double reportedMs, double nowMs, bool playing)
    {
        if (!_started || !playing)
        {
            _started = true;
            _anchorPos = _last = reportedMs;
            _anchorAt = nowMs;
            return reportedMs;
        }
        var predicted = _anchorPos + (nowMs - _anchorAt);
        var error = reportedMs - predicted;
        if (Math.Abs(error) > JumpMs)
        {
            _anchorPos = _last = reportedMs;
            _anchorAt = nowMs;
            return reportedMs;
        }
        // Lean a twentieth of the way to the report each read: drift goes in a fraction of a second, unseen.
        _anchorPos += error * 0.05;
        predicted += error * 0.05;
        _last = Math.Max(_last, predicted);
        return _last;
    }
}
