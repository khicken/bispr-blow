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

    // Soft masses with no outlines, matching the macOS art: a bruise, an acid glow half off the
    // edge, one lumpy body smeared downward, a fleshy mass with a void eaten out of it, one small
    // orange-red seed, and sideways smears. WPF drawings have no blur and no blend modes, so each
    // edge is feathered by stacking the shape at a few sizes, each faint, which keeps its lumps.
    // The page wash sits under cards, so everything there is fainter.
    static void Unhinged(DrawingGroup g, Rect f)
    {
        var h = f.Height;
        var m = Math.Min(f.Width, h);
        var rng = new Rng(61);
        var k = f.Width > h ? 0.45 : 1.0;
        Point At(double x, double y) => new(f.Left + f.Width * x, h * y);

        Soft(g, [Organic(At(0.18, 0.78), m * 0.5, 6, 0.35, 1.5, 0.8, -0.4, rng)], 0xB28CFF, 0.35 * k, 0.5);
        Soft(g, [Organic(At(0.95, 0.9), m * 0.32, 6, 0.3, 1.4, 0.9, 0.3, rng)], 0xD4FF3A, 0.55 * k, 0.45);

        var body = Organic(new Point(0, 0), m * 0.2, 11, 0.38, 1.3, 0.7, 0.2, rng);
        var top = At(0.66, 0.2);
        for (var i = 35; i >= 0; i--)
        {
            var t = i / 35.0;
            var (sx, sy) = (1 - t * 0.55, 1 + t * 0.4);
            var (dx, dy) = (top.X + Math.Sin(t * 5.5) * m * 0.05 * t, top.Y + t * h * 0.62);
            var copy = body.Select(p => new Point(p.X * sx + dx, p.Y * sy + dy));
            Fill(g, C(t < 0.55 ? 0x8A5CFFu : 0xFF6A3Du, (i == 0 ? 0.8 : 0.1 * (1 - t)) * k), Poly(copy, closed: true));
        }

        var flesh = At(0.3, 0.42);
        Soft(g, [Organic(flesh, m * 0.3, 7, 0.25, 0.85, 1.25, 0.6, rng),
                 Organic(new Point(flesh.X + m * 0.08, flesh.Y - m * 0.08), m * 0.13, 5, 0.4, 1.6, 0.7, -0.3, rng)],
             0xFF7FA8, 0.6 * k, 0.15);

        Soft(g, [Organic(At(0.84, 0.64), m * 0.08, 5, 0.2, 1.8, 0.6, -0.5, rng)], 0xFF4A1C, 0.8 * k, 0.6);

        for (var i = 0; i < 7; i++)
        {
            var y = h * rng.Range(0.15, 0.9);
            var x0 = f.Left + f.Width * rng.Range(0, 0.4);
            var length = f.Width * rng.Range(0.3, 0.9);
            var thick = m * rng.Range(0.005, 0.025);
            var lime = C(0xD4FF3A, 0.35 * k);
            var smear = new LinearGradientBrush(
                new GradientStopCollection { new GradientStop(C(0xD4FF3A, 0), 0), new GradientStop(lime, 0.5), new GradientStop(C(0xD4FF3A, 0), 1) },
                new Point(0, 0.5), new Point(1, 0.5));
            Paint(g, smear, new EllipseGeometry(new Rect(x0, y, length, thick)));
        }
    }

    // A closed lumpy outline: random radii around a circle, eased between, then stretched and turned.
    static List<Point> Organic(Point c, double r, int lobes, double wobble, double sx, double sy, double tilt, Rng rng)
    {
        var radii = Enumerable.Range(0, lobes).Select(_ => r * rng.Range(1 - wobble, 1 + wobble)).ToArray();
        var pts = new List<Point>();
        for (var i = 0; i < 64; i++)
        {
            var t = i / 64.0 * lobes;
            var n = (int)t;
            var u = t - n;
            u = u * u * (3 - 2 * u);
            var rad = radii[n % lobes] * (1 - u) + radii[(n + 1) % lobes] * u;
            var a = i / 64.0 * Math.PI * 2;
            var (x, y) = (Math.Cos(a) * rad * sx, Math.Sin(a) * rad * sy);
            pts.Add(new Point(c.X + x * Math.Cos(tilt) - y * Math.Sin(tilt), c.Y + x * Math.Sin(tilt) + y * Math.Cos(tilt)));
        }
        return pts;
    }

    // Stand-in for a blur: the shape (and any hole cut from it) drawn seven times, scaled about its
    // first ring's centre from (1 - spread/2) to (1 + spread/2), so the layers pile up to `alpha` in
    // the middle and thin out across the edge.
    static void Soft(DrawingGroup g, List<Point>[] rings, uint rgb, double alpha, double spread)
    {
        const int layers = 7;
        var each = 1 - Math.Pow(1 - alpha, 1.0 / layers);
        var cx = rings[0].Average(p => p.X);
        var cy = rings[0].Average(p => p.Y);
        for (var i = 0; i < layers; i++)
        {
            var s = 1 + spread * (i / (double)(layers - 1) - 0.5);
            var group = new GeometryGroup { FillRule = FillRule.EvenOdd };
            foreach (var ring in rings)
                group.Children.Add(Poly(ring.Select(p => new Point(cx + (p.X - cx) * s, cy + (p.Y - cy) * s)), closed: true));
            Fill(g, C(rgb, each), group);
        }
    }

    static void Paint(DrawingGroup g, Brush b, Geometry geo)
    {
        b.Freeze();
        geo.Freeze();
        g.Children.Add(new GeometryDrawing(b, null, geo));
    }
}
