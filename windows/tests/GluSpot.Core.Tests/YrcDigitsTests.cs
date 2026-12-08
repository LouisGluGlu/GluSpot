using GluSpot.Core.Lyrics;

namespace GluSpot.Core.Tests;

public class YrcDigitsTests
{
    [Fact]
    public void Numeric_words_are_kept()
    {
        var s = LyricSheet.Parse(new LyricSource("[22500,2000](22500,1000,0)Line (23500,1000,0)10", "", ""));
        Assert.Equal("Line 10", s.Lines[0].Text);
    }
}
