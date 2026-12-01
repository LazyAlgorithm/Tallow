using System;
using Tallow;

namespace SuiteBaseline3D;

// D5g: the playable 2D fixture's script. It sits on the falling sprite, records the first planar
// collision it is told about and, after a fixed number of ticks, prints one comparable result line.
// The same line from the editor's Play and from an exported player must match exactly.
public sealed class Playable2DProbe : Script
{
    private int _ticks, _enters, _firstTick = -1;
    private string _other = "";
    private bool _reported;

    public override void OnCollisionEnter2D(Collision2D collision)
    {
        if (_enters++ == 0)
        {
            _firstTick = _ticks;
            _other = collision.GameObject.Name;
        }
    }

    public override void FixedUpdate(float deltaTime)
    {
        _ticks++;
        if (_ticks < 240 || _reported)
            return;
        _reported = true;
        var p = GameObject.Transform.Position;
        bool ok = _enters == 1 && _other == "Ground" && MathF.Abs(p.Y + 2.2f) < 0.05f && p.Z == 0;
        Console.WriteLine($"D5g playable RESULT {(ok ? "PASS" : "FAIL")} enter={_enters} tick={_firstTick} other={_other} " +
            $"x={BitConverter.SingleToInt32Bits(p.X):X8} y={BitConverter.SingleToInt32Bits(p.Y):X8} y~{p.Y:F4}");
    }
}
