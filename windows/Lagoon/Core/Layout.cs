using System;

namespace Lagoon.Core;

/// <summary>
/// All sizes of the island, in device-independent pixels. Exactly one row is open at a time, so the total
/// height depends only on the number of rows and nothing jumps while the pointer moves.
/// </summary>
public static class Layout
{
    public const double ClosedWidth = 148, NoticeWidth = 340, ClosedHeight = 32;
    public const double OpenWidth = 440, Top = 10, Row = 38, OpenRow = 100, Footer = 26, Inset = 10;

    public static double OpenHeight(int rows) => Top + OpenRow + Math.Max(0, rows - 1) * Row + Footer;

    /// <summary>Share of a row that is open: 1 = open, 0 = one line, fractional while the highlight glides.</summary>
    public static double Openness(int index, double focus) => Math.Max(0, 1 - Math.Abs(index - focus));

    /// <summary>Row under a point <paramref name="y"/> below the top of the screen, or -1.</summary>
    public static int RowAt(double y, int focus, int count)
    {
        var top = Top;
        if (y < top) return -1;
        for (var i = 0; i < count; i++)
        {
            top += i == focus ? OpenRow : Row;
            if (y < top) return i;
        }
        return -1;
    }
}
