using System.Windows;
using System.Windows.Media;

namespace BisprBlow;

// The shapes a built-in theme draws over its gradient: drawn in code from a fixed seed, so every
// run paints the same picture, and kept low in contrast so text on top stays readable.
public enum Motif { None, Tide, Dune, Aurora, Unhinged }

static class Motifs
{
    public static void Draw(DrawingGroup group, Motif motif, Rect f)
    {
        switch (motif)
        {
            case Motif.Tide: Tide(group, f); break;
            case Motif.Dune: Dune(group, f); break;
            case Motif.Aurora: Aurora(group, f); break;
            case Motif.Unhinged: Unhinged(group, f); break;
        }
    }

    static Color C(uint rgb, double alpha) =>
        Color.FromArgb((byte)Math.Round(alpha * 255), (byte)(rgb >> 16), (byte)(rgb >> 8), (byte)rgb);

    // A small seeded generator, the same sequence every time.
    sealed class Rng(ulong seed)
    {
        ulong s = seed;
        public double Next() { s = s * 6364136223846793005UL + 1442695040888963407UL; return (s >> 11) / (double)(1UL << 53); }
        public double Range(double a, double b) => a + Next() * (b - a);
    }

    static void Fill(DrawingGroup g, Color c, Geometry geo)
    {
        geo.Freeze();
        g.Children.Add(new GeometryDrawing(new SolidColorBrush(c), null, geo));
    }

    static void Line(DrawingGroup g, Color c, double thickness, Geometry geo, bool round = true)
    {
        geo.Freeze();
        var pen = new Pen(new SolidColorBrush(c), thickness)
        {
            StartLineCap = round ? PenLineCap.Round : PenLineCap.Flat, EndLineCap = round ? PenLineCap.Round : PenLineCap.Flat,
            LineJoin = round ? PenLineJoin.Round : PenLineJoin.Miter,
        };
        g.Children.Add(new GeometryDrawing(null, pen, geo));
    }

    static Geometry Circle(double x, double y, double r) => new EllipseGeometry(new Point(x, y), r, r);

    // A sine curve across the frame, as points.
    static List<Point> Wave(Rect f, double y, double amp, double cycles, double phase, int steps = 48)
    {
        var pts = new List<Point>();
        for (var i = 0; i <= steps; i++)
        {
            var t = i / (double)steps;
            pts.Add(new Point(f.Left + t * f.Width, y + Math.Sin((t * cycles + phase) * Math.PI * 2) * amp));
        }
        return pts;
    }

    static Geometry Poly(IEnumerable<Point> pts, bool closed = false)
    {
        var list = pts.ToList();
        var geo = new StreamGeometry();
        using (var ctx = geo.Open())
        {
            ctx.BeginFigure(list[0], closed, closed);
            ctx.PolyLineTo(list.Skip(1).ToList(), true, true);
        }
        return geo;
    }

    // The area under a wave down to the bottom edge, or a band of the given depth.
    static Geometry Band(Rect f, double y, double amp, double cycles, double phase, double depth)
    {
        var top = Wave(f, y, amp, cycles, phase);
        var bottom = top.AsEnumerable().Reverse().Select(p => new Point(p.X, depth >= 1000 ? f.Bottom + 1 : p.Y + depth));
        return Poly(top.Concat(bottom), closed: true);
    }

    static Geometry Star(Point c, double outer, double inner, int points, double tilt)
    {
        var pts = new List<Point>();
        for (var i = 0; i < points * 2; i++)
        {
            var r = i % 2 == 0 ? outer : inner;
            var a = tilt + i * Math.PI / points - Math.PI / 2;
            pts.Add(new Point(c.X + Math.Cos(a) * r, c.Y + Math.Sin(a) * r));
        }
        return Poly(pts, closed: true);
    }

    static Geometry Zigzag(Point from, double step, int count, double rise, double tilt)
    {
        var pts = new List<Point>();
        for (var i = 0; i <= count; i++)
        {
            var dx = i * step;
            var dy = i % 2 == 0 ? 0 : rise;
            pts.Add(new Point(from.X + dx * Math.Cos(tilt) - dy * Math.Sin(tilt), from.Y + dx * Math.Sin(tilt) + dy * Math.Cos(tilt)));
        }
        return Poly(pts);
    }

    static Geometry Squiggle(Point from, double length, double amp, double cycles, double tilt)
    {
        var pts = new List<Point>();
        for (var i = 0; i <= 28; i++)
        {
            var t = i / 28.0;
            var dx = t * length;
            var dy = Math.Sin(t * cycles * Math.PI * 2) * amp;
            pts.Add(new Point(from.X + dx * Math.Cos(tilt) - dy * Math.Sin(tilt), from.Y + dx * Math.Sin(tilt) + dy * Math.Cos(tilt)));
        }
        return Poly(pts);
    }

    static Geometry Blob(Point c, double r, Rng rng)
    {
        var pts = new List<Point>();
        const int n = 9;
        var radii = Enumerable.Range(0, n).Select(_ => r * rng.Range(0.7, 1.15)).ToArray();
        for (var i = 0; i < 48; i++)
        {
            var t = i / 48.0 * n;
            var k = (int)t;
            var u = t - k;
            u = u * u * (3 - 2 * u);
            var rad = radii[k % n] * (1 - u) + radii[(k + 1) % n] * u;
            var a = i / 48.0 * Math.PI * 2;
            pts.Add(new Point(c.X + Math.Cos(a) * rad, c.Y + Math.Sin(a) * rad));
        }
        return Poly(pts, closed: true);
    }

    static Geometry Sparkle(Point c, double r) => Star(c, r, r * 0.22, 4, 0);

    // Wave bands, ripples and bubbles.
    static void Tide(DrawingGroup g, Rect f)
    {
        var h = f.Height;
        Fill(g, C(0x22D3EE, 0.07), Band(f, h * 0.30, h * 0.035, 1.4, 0.00, h * 0.10));
        Fill(g, C(0x38BDF8, 0.07), Band(f, h * 0.52, h * 0.045, 1.1, 0.30, h * 0.14));
        Fill(g, C(0x1D4ED8, 0.12), Band(f, h * 0.78, h * 0.04, 1.6, 0.60, 1000));
        foreach (var (x, y, r) in new[] { (0.78, 0.22, 0.05), (0.18, 0.66, 0.04) })
            for (var i = 1; i <= 4; i++)
                Line(g, C(0x7DE8FA, 0.20 - i * 0.03), 0.35, new EllipseGeometry(new Point(f.Left + f.Width * x, h * y), h * r * i, h * r * i * 0.55));
        var rng = new Rng(11);
        for (var i = 0; i < 14; i++)
        {
            var r = rng.Range(0.5, 1.6);
            var p = new Point(f.Left + f.Width * rng.Range(0.05, 0.95), h * rng.Range(0.1, 0.95));
            Line(g, C(0xBAF3FF, rng.Range(0.14, 0.26)), 0.3, Circle(p.X, p.Y, r));
            Fill(g, C(0xFFFFFF, 0.06), Circle(p.X - r * 0.3, p.Y - r * 0.3, r * 0.3));
        }
    }

    // Layered dunes, a low sun and grain.
    static void Dune(DrawingGroup g, Rect f)
    {
        var h = f.Height;
        Fill(g, C(0xF5B971, 0.30), Circle(f.Left + f.Width * 0.72, h * 0.62, h * 0.11));
        Fill(g, C(0xFFD9A8, 0.20), Circle(f.Left + f.Width * 0.72, h * 0.62, h * 0.16));
        Fill(g, C(0xC2562B, 0.09), Band(f, h * 0.62, h * 0.04, 0.9, 0.10, 1000));
        Fill(g, C(0xA8441F, 0.10), Band(f, h * 0.76, h * 0.05, 1.2, 0.55, 1000));
        Fill(g, C(0x7A2E12, 0.10), Band(f, h * 0.90, h * 0.035, 1.0, 0.25, 1000));
        var rng = new Rng(23);
        for (var i = 0; i < 90; i++)
            Fill(g, C(0x7A2E12, rng.Range(0.07, 0.16)), Circle(f.Left + f.Width * rng.Next(), h * rng.Range(0.05, 1.0), rng.Range(0.18, 0.5)));
    }

    // Slow ribbons and small stars.
    static void Aurora(DrawingGroup g, Rect f)
    {
        var h = f.Height;
        Line(g, C(0x2DD4BF, 0.10), h * 0.045, Poly(Wave(f, h * 0.30, h * 0.07, 0.9, 0.00)));
        Line(g, C(0x8B5CF6, 0.12), h * 0.035, Poly(Wave(f, h * 0.38, h * 0.08, 1.1, 0.35)));
        Line(g, C(0x7DF9E6, 0.07), h * 0.020, Poly(Wave(f, h * 0.46, h * 0.06, 1.3, 0.70)));
        Line(g, C(0x2DD4BF, 0.07), h * 0.06, Poly(Wave(f, h * 0.80, h * 0.06, 0.8, 0.20)));
        var rng = new Rng(37);
        for (var i = 0; i < 34; i++)
            Fill(g, C(0xFFFFFF, rng.Range(0.25, 0.65)), Circle(f.Left + f.Width * rng.Next(), h * rng.Range(0.02, 0.75), rng.Range(0.2, 0.55)));
        for (var i = 0; i < 4; i++)
            Fill(g, C(0xFFFFFF, 0.5), Sparkle(new Point(f.Left + f.Width * rng.Range(0.08, 0.92), h * rng.Range(0.05, 0.6)), rng.Range(1.4, 2.4)));
    }

    // Loud on purpose. The ink stays near-black violet; every shape sits under it at partial strength.
    static void Unhinged(DrawingGroup g, Rect f)
    {
        var h = f.Height;
        var rng = new Rng(61);
        uint[] loud = [0xFF00A8, 0xC6FF3D, 0x00E5FF, 0xFFD60A, 0x8B27C9, 0xFF6B00];
        Point At(double x, double y) => new(f.Left + f.Width * x, h * y);
        for (var i = 0; i < 6; i++)
            Fill(g, C(loud[i], 0.34), Blob(At(rng.Range(0.05, 0.95), rng.Range(0.05, 0.95)), h * rng.Range(0.10, 0.20), rng));
        for (var i = 0; i < 4; i++)
            Line(g, C(loud[(i * 2 + 1) % 6], 0.55), h * 0.014, Zigzag(At(rng.Range(0.0, 0.7), rng.Range(0.1, 0.9)), h * 0.045, 9, h * 0.04, rng.Range(-0.5, 0.5)), round: false);
        for (var i = 0; i < 4; i++)
            Line(g, C(loud[(i * 2) % 6], 0.50), h * 0.016, Squiggle(At(rng.Range(0.0, 0.7), rng.Range(0.05, 0.95)), f.Width * 0.30, h * 0.03, 3, rng.Range(-0.6, 0.6)));
        for (var i = 0; i < 6; i++)
            Fill(g, C(loud[(i + 2) % 6], 0.50), Star(At(rng.Range(0.05, 0.95), rng.Range(0.05, 0.95)), h * rng.Range(0.035, 0.07), h * 0.02, 5, rng.Range(-0.8, 0.8)));
        for (var i = 0; i < 10; i++)
            Fill(g, C(0xFFFFFF, 0.75), Sparkle(At(rng.Range(0.03, 0.97), rng.Range(0.03, 0.97)), h * rng.Range(0.015, 0.035)));
        for (var i = 0; i < 5; i++)
            Line(g, C(0x1B0033, 0.25), h * 0.008, Circle(f.Left + f.Width * rng.Range(0.05, 0.95), h * rng.Range(0.05, 0.95), h * rng.Range(0.02, 0.05)));
    }
}
