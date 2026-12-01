using System;
using System.Collections.Generic;
using System.Numerics;
using Tallow;

namespace SuiteBaseline3D;

// D12d: the sample's mixed content working together. The hero carries a lit normal-mapped sprite, both
// bodies, a sound and this one script; the 2D owner stands it on the tilemap while the 3D crate lands
// on its follower. D walks and Space hops, from the same keys the 3D puppet reads.
public sealed class ContentHeroProbe : Script
{
    private const int SettledTick = 90, HopTick = 215, ReportTick = 330;
    private const float Rest = -0.93f;
    private readonly SortedSet<string> _hit2D = new(), _hit3D = new(), _frames = new();
    private readonly List<string> _failed = new();
    private int _tick, _checks, _keyFrames;
    private float _walkStart, _top = float.MinValue, _armLow = float.MaxValue, _armHigh = float.MinValue;
    private bool _walking, _hop;

    /// <summary>Whether the hero's own sound was heard playing just after its hop.</summary>
    public static bool HopSound { get; private set; }

    public override void OnCollisionEnter2D(Collision2D collision) => _hit2D.Add(collision.GameObject.Name);
    public override void OnCollisionEnter(Collision collision) => _hit3D.Add(collision.GameObject.Name);

    public override void Start() => HopSound = false;

    private void Check(string name, bool passed, string detail = "")
    {
        _checks++;
        if (passed)
            return;
        _failed.Add(name);
        Console.WriteLine($"D12d world FAIL {name} tick={_tick} {detail}");
    }

    public override void LocalUpdate(float deltaTime)
    {
        if (Input.GetKey(KeyCode.D))
            _keyFrames++;
        if (Input.GetKeyDown(KeyCode.Space))
            _hop = true;
    }

    public override void FixedUpdate(float deltaTime)
    {
        _tick++;
        var body = GameObject.GetComponent<Rigidbody2D>();
        if (Input.GetKey(KeyCode.D) != _walking)
        {
            _walking = !_walking;
            body.SetVelocity(new(_walking ? 1 : 0, body.LinearVelocity.Y));
        }
        else if (_walking)
            body.SetVelocity(new(1, body.LinearVelocity.Y));
        if (_hop)
        {
            _hop = false;
            body.AddImpulse(new(0, body.Mass * 2.5f));
            GameObject.GetComponent<AudioSource>().Play();
        }
        if (_tick == HopTick + 15)
            HopSound = GameObject.GetComponent<AudioSource>().IsPlaying;
        if (_tick > HopTick)
            _top = MathF.Max(_top, Transform.Position.Y);

        _frames.Add(Scene.Find("Blinker")!.Value.GetComponent<SpriteRenderer>().Texture);
        // Bone positions are in the rig's pixel units.
        if (Scene.Find("Puppet")!.Value.GetComponent<Skeleton2D>().TryGetBonePosition("lower", out var arm))
        {
            _armLow = MathF.Min(_armLow, arm.Y);
            _armHigh = MathF.Max(_armHigh, arm.Y);
        }

        if (_tick == SettledTick)
            Settled();
        if (_tick == ReportTick)
            Report();
    }

    private void Settled()
    {
        var p = Transform.Position;
        _walkStart = p.X;
        Check("owner", Transform.ResolvedPhysicsPoseOwner == PhysicsPoseSource.Physics2D);
        Check("stands-on-tilemap", MathF.Abs(p.Y - Rest) < 0.03f, $"y={p.Y}");
        var ground = Scene.RaycastHit2D(new(2.6f, 0), -Vector2.UnitY, 5);
        Check("tilemap-2d", ground is { } a && a.HitObject?.Name == "Ground" && MathF.Abs(a.Distance - 1.25f) < 1e-3f,
            $"hit={ground?.HitObject?.Name} distance={ground?.Distance}");
        var floor = Scene.RaycastHit(new Vector3(2.6f, 0, 0), -Vector3.UnitY, 5);
        Check("floor-3d", floor is { } b && b.HitObject?.Name == "Ground" && MathF.Abs(b.Distance - 1.25f) < 1e-3f,
            $"hit={floor?.HitObject?.Name} distance={floor?.Distance}");
    }

    private void Report()
    {
        var p = Transform.Position;
        var puppet = Scene.Find("Puppet")!.Value;
        var blinker = Scene.Find("Blinker")!.Value;
        var lamp = Scene.Find("Lamp")!.Value;
        Check("composition",
            GameObject.GetComponent<SpriteRenderer>().IsValid && GameObject.GetComponent<Rigidbody2D>().IsValid &&
            GameObject.GetComponent<Rigidbody>().IsValid &&
            puppet.GetComponent<Skeleton2D>().IsValid && puppet.GetComponent<Animator2D>().IsValid &&
            puppet.GetComponent<Rigidbody>().IsValid &&
            blinker.GetComponent<SpriteRenderer>().IsValid && blinker.GetComponent<Animator2D>().IsValid &&
            blinker.GetComponent<MeshRenderer>().IsValid &&
            lamp.GetComponent<MeshRenderer>().IsValid && lamp.GetComponent<Light2D>().IsValid);
        Check("normal-mapped",
            GameObject.GetComponent<SpriteRenderer>().NormalMap == "Sprites/detailed_n.png" &&
            !GameObject.GetComponent<SpriteRenderer>().Unlit);
        Check("vector-art", Scene.Find("Badge")!.Value.GetComponent<SpriteRenderer>().Texture == "Art/badge.png");
        Check("both-collisions", _hit2D.Contains("Ground") && _hit3D.Contains("Crate"));
        // Neither world reports the other's contacts: the crate has no planar body.
        Check("worlds-apart", !_hit2D.Contains("Crate"));
        Check("key-walk", _keyFrames == 60 && MathF.Abs(p.X - _walkStart - 1) < 0.05f, $"frames={_keyFrames} x={_walkStart}->{p.X}");
        Check("key-hop", _top > Rest + 0.15f && MathF.Abs(p.Y - Rest) < 0.03f, $"top={_top} y={p.Y}");
        Check("frame-animation",
            _frames.SetEquals(new[] { "Art/blink_open.png", "Art/blink_shut.png" }) &&
            blinker.GetComponent<Animator2D>().CurrentClip == "idle", string.Join(",", _frames));
        Check("skeletal-animation",
            _armHigh - _armLow > 20 && puppet.GetComponent<Animator2D>().CurrentClip == "wave",
            $"arm={_armLow}..{_armHigh}");
        Console.WriteLine($"D12d world contacts 2d=[{string.Join(",", _hit2D)}] 3d=[{string.Join(",", _hit3D)}] " +
            $"hero=({p.X:F4},{p.Y:F4}) top={_top:F4} arm={_armLow:F4}..{_armHigh:F4}");
        Console.WriteLine($"D12d world RESULT {(_failed.Count == 0 ? "PASS" : "FAIL")} checks={_checks} failed=[{string.Join(",", _failed)}]");
    }
}
