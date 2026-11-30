using System;
using Tallow;

namespace TilemapFixture;

// D9a: the exported tilemap fixture's script. Boxes fall onto tile collision at chunk edges, negative cells, a hole,
// the hole's edge, a layer without collision and a half-height ledge; one more slides down a tilted tilemap across
// three chunk edges. After a fixed number of ticks it prints one comparable result line.
public sealed class TilemapProbe : Script
{
    private const int Ticks = 600;
    private const float Tilt = MathF.PI / 30; // 6 degrees
    private int _ticks, _enters;
    private string _other = "";
    private float _x, _step, _low = float.MaxValue, _high = float.MinValue;
    private float _leastGain = float.MaxValue, _mostGain = float.MinValue;

    public override void OnCollisionEnter2D(Collision2D collision)
    {
        if (_enters++ == 0)
            _other = collision.GameObject.Name;
    }

    private System.Numerics.Vector3 At(string name) => Scene.Find(name)!.Value.Transform.Position;

    public override void FixedUpdate(float deltaTime)
    {
        if (++_ticks > Ticks)
            return;
        // The slider in the ramp's own coordinates.
        var slider = At("Slider");
        float dx = slider.X, dy = slider.Y - 40;
        float x = MathF.Cos(Tilt) * dx - MathF.Sin(Tilt) * dy;
        float y = MathF.Sin(Tilt) * dx + MathF.Cos(Tilt) * dy;
        if (_ticks > 30)
        {
            _low = MathF.Min(_low, y);
            _high = MathF.Max(_high, y);
            // How much further it went than on the tick before, against what gravity along the slope adds. A catch on a
            // seam would take speed away.
            float gain = (x - _x - _step) / (9.81f * MathF.Sin(Tilt) * deltaTime * deltaTime);
            _leastGain = MathF.Min(_leastGain, gain);
            _mostGain = MathF.Max(_mostGain, gain);
        }
        _step = x - _x;
        _x = x;
        if (_ticks < Ticks)
            return;

        var corner = At("Corner");
        var negative = At("Negative");
        var hole = At("Hole");
        var edge = At("Edge");
        var decor = At("Decor");
        var ledge = At("Ledge");
        bool Rests(System.Numerics.Vector3 p, float px, float py) => MathF.Abs(p.X - px) < 0.02f && MathF.Abs(p.Y - py) < 0.02f;
        bool boxes = Rests(corner, 0, 1.4f) && Rests(negative, -16, -2.6f) && Rests(edge, 4.9f, -2.6f) &&
            Rests(decor, -10.5f, -2.6f) && Rests(ledge, 16, 0.9f);
        bool falls = hole.Y < -20 && MathF.Abs(hole.X - 6) < 0.02f;
        bool slides = _x > 5 && _low > 0.38f && _high < 0.42f && _leastGain > 0.5f && _mostGain < 1.5f;
        bool contact = _enters == 1 && _other == "Level";
        Console.WriteLine($"D9a RESULT {(boxes && falls && slides && contact ? "PASS" : "FAIL")} boxes={boxes} falls={falls} " +
            $"slides={slides} contact={_enters}:{_other} corner={corner.X:F3},{corner.Y:F3} negative={negative.Y:F3} " +
            $"edge={edge.Y:F3} decor={decor.Y:F3} ledge={ledge.Y:F3} hole={hole.Y:F1} slider={_x:F3} height={_low:F4}..{_high:F4} " +
            $"gain={_leastGain:F3}..{_mostGain:F3} bits={BitConverter.SingleToInt32Bits(slider.X):X8}");
    }
}
