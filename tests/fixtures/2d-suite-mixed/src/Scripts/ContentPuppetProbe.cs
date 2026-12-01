using System;
using Tallow;

namespace SuiteBaseline3D;

// D12d: the skeletal puppet stands on the 3D floor and hops on the key the 2D hero also reads.
public sealed class ContentPuppetProbe : Script
{
    private int _tick, _hitTick;
    private float _rest, _top = float.MinValue;
    private bool _hop, _landed;

    public override void OnCollisionEnter(Collision collision) => _landed |= collision.GameObject.Name == "Ground";

    public override void LocalUpdate(float deltaTime)
    {
        if (Input.GetKeyDown(KeyCode.Space))
            _hop = true;
    }

    public override void FixedUpdate(float deltaTime)
    {
        _tick++;
        var body = GameObject.GetComponent<Rigidbody>();
        if (_tick == 90)
            _rest = Transform.Position.Y;
        if (_hop)
        {
            _hop = false;
            _hitTick = _tick;
            body.AddImpulse(new(0, body.Mass * 2.5f, 0));
        }
        if (_hitTick > 0)
            _top = MathF.Max(_top, Transform.Position.Y);
        if (_tick != 320)
            return;
        bool rest = _landed && MathF.Abs(_rest + 1.25f) < 0.03f;
        bool hop = _hitTick > 0 && _top > _rest + 0.15f;
        Console.WriteLine($"D12d puppet rest={_rest:F4} top={_top:F4} " +
            $"RESULT {(rest && hop ? "PASS" : "FAIL")} checks=2 failed=[{(rest ? "" : "stands-on-3d")}{(hop ? "" : " key-hop")}]");
    }
}
