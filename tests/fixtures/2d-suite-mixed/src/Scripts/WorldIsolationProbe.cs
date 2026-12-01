using System;
using System.Collections.Generic;
using System.Numerics;
using Tallow;

namespace SuiteBaseline3D;

// D12a: gravity and collision-filter changes in one world leave the other world's motion unchanged,
// in both directions. Falling bodies measure gravity as the velocity gained each tick.
public sealed class WorldIsolationProbe : Script
{
    private const float Dt = 1f / 60f, Near = 1e-4f;
    private readonly List<string> _failed = new();
    private int _tick, _checks, _gravityChecks;
    private float _g2, _g3, _v2, _v3, _rest2, _rest3;

    private GameObject Named(string name) => Scene.Find(name)!.Value;
    private float Speed2 => Named("Fall2D").GetComponent<Rigidbody2D>().LinearVelocity.Y;
    private float Speed3 => Named("Fall3D").GetComponent<Rigidbody>().Velocity.Y;
    private float Y(string name) => Named(name).Transform.Position.Y;

    public override void Start() => Gravity(0, 0);

    private void Check(string name, bool passed, string detail = "")
    {
        _checks++;
        if (passed)
            return;
        _failed.Add($"{name}@{_tick}");
        Console.WriteLine($"D12a isolation FAIL {name} tick={_tick} {detail}");
    }

    private void Gravity(float planar, float spatial)
    {
        Check("set-gravity2d", Scene.SetGravity2D(new(0, planar)));
        PhysicsSettings.SetGravity(Scene, new(0, spatial, 0));
        _g2 = planar;
        _g3 = spatial;
    }

    public override void FixedUpdate(float deltaTime)
    {
        _tick++;
        // Observe the previous tick under the gravity that was in force for it.
        if (_tick is > 2 and <= 50)
        {
            float v2 = Speed2, v3 = Speed3;
            _gravityChecks++;
            Check("gravity2d", MathF.Abs(v2 - _v2 - _g2 * Dt) <= Near, $"gained={v2 - _v2} expected={_g2 * Dt}");
            Check("gravity3d", MathF.Abs(v3 - _v3 - _g3 * Dt) <= Near, $"gained={v3 - _v3} expected={_g3 * Dt}");
        }
        _v2 = Speed2;
        _v3 = Speed3;
        // While the other world's filter changes, the untouched resting body does not move.
        if (_tick is > 100 and <= 130)
            Check("filter2d-leaves-3d", MathF.Abs(Y("Rest3D") - _rest3) <= Near, $"y={Y("Rest3D")} rest={_rest3}");
        if (_tick is > 220 and <= 250)
            Check("filter3d-leaves-2d", MathF.Abs(Y("Rest2D") - _rest2) <= Near, $"y={Y("Rest2D")} rest={_rest2}");

        switch (_tick)
        {
            case 5: Gravity(0, -6); break;
            case 20:
                Check("gravity3d-only", Speed2 == 0 && Speed3 < -1, $"v2={Speed2} v3={Speed3}");
                Gravity(-12, -6); break;
            case 35: Gravity(-12, -3); break;
            case 50: Gravity(-9.81f, -9.81f); break;

            case 100:
                _rest2 = Y("Rest2D"); _rest3 = Y("Rest3D");
                Check("settled", MathF.Abs(_rest2 + 0.5f) < 0.05f && MathF.Abs(_rest3 + 0.5f) < 0.05f, $"2d={_rest2} 3d={_rest3}");
                var shape = Named("Rest2D").GetComponent<Collider2D>();
                Check("mask-default", shape.Mask == -1, $"mask={shape.Mask}");
                shape.Mask = 0;
                break;
            case 130:
                Check("filter2d-falls", Y("Rest2D") < -1.5f, $"y={Y("Rest2D")}");
                var restored = Named("Rest2D").GetComponent<Collider2D>();
                restored.Mask = -1;
                Check("mask-restored", restored.Mask == -1, $"mask={restored.Mask}");
                Named("Rest2D").Transform.Position = new(60, 0, 0);
                Named("Rest2D").GetComponent<Rigidbody2D>().SetVelocity(Vector2.Zero);
                break;
            case 220:
                _rest2 = Y("Rest2D"); _rest3 = Y("Rest3D");
                Check("resettled", MathF.Abs(_rest2 + 0.5f) < 0.05f && MathF.Abs(_rest3 + 0.5f) < 0.05f, $"2d={_rest2} 3d={_rest3}");
                // Project layer 1 collides with nothing.
                Named("Rest3D").SetLayer(1);
                // A sleeping body keeps its contact until something wakes it.
                var rest = Named("Rest3D").GetComponent<Rigidbody>();
                rest.Velocity = new(0, -0.01f, 0);
                break;
            case 250: Check("filter3d-falls", Y("Rest3D") < -1.5f, $"y={Y("Rest3D")}"); break;
            case 255:
                Console.WriteLine($"D12a isolation gravityTicks={_gravityChecks} rest2d={_rest2:F4} checks={_checks} " +
                    $"failed=[{string.Join(",", _failed)}] RESULT {(_failed.Count == 0 ? "PASS" : "FAIL")}");
                break;
        }
    }
}
