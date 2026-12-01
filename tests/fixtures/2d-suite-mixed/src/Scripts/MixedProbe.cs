using System;
using System.Collections.Generic;
using System.Numerics;
using Tallow;

namespace SuiteBaseline3D;

// D12: one ordinary script on one GameObject that carries both renderers and both physics bodies.
// MixedAuto3D resolves the shared pose to the 3D body; MixedPlanarOwner saves the Physics2D policy.
public sealed class MixedProbe : Script
{
    private const int SettledTick = 150, ReportTick = 330;
    private int _awakes, _starts, _ticks;
    private bool _planar, _reported;
    private readonly SortedSet<string> _hit2D = new(), _hit3D = new(), _in2D = new(), _in3D = new();
    private readonly List<string> _failed = new();
    private int _checks;
    private Vector3 _settled;

    public override void Awake() => _awakes++;

    public override void OnCollisionEnter2D(Collision2D collision) => _hit2D.Add(collision.GameObject.Name);
    public override void OnCollisionEnter(Collision collision) => _hit3D.Add(collision.GameObject.Name);
    public override void OnTriggerEnter2D(GameObject other) => _in2D.Add(other.Name);
    public override void OnTriggerEnter(GameObject other) => _in3D.Add(other.Name);

    public override void Start()
    {
        _starts++;
        _planar = Transform.PhysicsPoseOwner == PhysicsPoseOwner.Physics2D;
        Check("composition",
            GameObject.GetComponent<SpriteRenderer>().IsValid && GameObject.GetComponent<MeshRenderer>().IsValid &&
            GameObject.GetComponent<Rigidbody2D>().IsValid && GameObject.GetComponent<Collider2D>().IsValid &&
            GameObject.GetComponent<Rigidbody>().IsValid && GameObject.GetComponent<BoxCollider>().IsValid &&
            GameObject.GetComponents<MixedProbe>().Length == 1);
    }

    public override void FixedUpdate(float deltaTime)
    {
        _ticks++;
        if (_ticks == SettledTick)
            Settled();
        if (_ticks == ReportTick && !_reported)
            Report();
    }

    public override void OnDestroy() =>
        Console.WriteLine($"D12 mixed lifecycle awake={_awakes} start={_starts} destroy=1 ticks={_ticks}");

    private void Check(string name, bool passed)
    {
        _checks++;
        if (!passed)
            _failed.Add(name);
    }

    // The body has come to rest on its owner's floor: check the pose, the follower and the typed
    // refusals, then drop a peer of the follower's dimension on it.
    private void Settled()
    {
        var p = Transform.Position;
        _settled = p;
        var body2 = GameObject.GetComponent<Rigidbody2D>();
        var body3 = GameObject.GetComponent<Rigidbody>();
        // 3D cube half height 0.5 on the 3D floor top (0); planar box half height 0.25 on the 2D floor top (-4).
        float expected = _planar ? -3.75f : 0.5f;
        Console.WriteLine($"D12 mixed settled owner={Transform.ResolvedPhysicsPoseOwner} x={p.X:F5} y={p.Y:F5} z={p.Z:F5}");
        bool owned = Transform.ResolvedPhysicsPoseOwner == (_planar ? PhysicsPoseSource.Physics2D : PhysicsPoseSource.Physics3D);
        Check("owner", owned);
        // The probes below push the follower body; on an edited actor that body may be the owner.
        if (!owned) return;
        Check("settled", MathF.Abs(p.Y - expected) < 0.05f && MathF.Abs(p.X) < 1e-4f && MathF.Abs(p.Z - 2) < 1e-5f);

        // The follower is where the owner put it: ray it from the side and from below in its own world.
        float side = _planar ? Distance3D(new(-3, p.Y, 2), Vector3.UnitX) : Distance2D(new(-3, p.Y), Vector2.UnitX);
        float below = _planar ? Distance3D(new(0, p.Y - 1, 2), Vector3.UnitY) : Distance2D(new(0, p.Y - 1), Vector2.UnitY);
        float halfHeight = _planar ? 0.5f : 0.25f;
        Console.WriteLine($"D12 mixed follower side={side:F6} below={below:F6}");
        Check("follow", MathF.Abs(side - (p.X + 2.5f)) <= 1e-4f && MathF.Abs(below - (1 - halfHeight)) <= 1e-4f);

        // Each world's query sees only its own floor, although both span the same x.
        var ray2 = Scene.RaycastHit2D(new(3, 5), -Vector2.UnitY, 20);
        var ray3 = Scene.RaycastHit(new Vector3(3, 5, 2), -Vector3.UnitY, 20);
        Check("query2d", ray2 is { } a && a.HitObject?.Name == "Floor2D" && MathF.Abs(a.Distance - 9) < 1e-4f);
        Check("query3d", ray3 is { } b && b.HitObject?.Name == "Floor3D" && MathF.Abs(b.Distance - 5) < 1e-3f);

        if (_planar)
        {
            Check("follower-refused", !body3.AddImpulse(new Vector3(50, 50, 0)) && !body3.AddForce(new Vector3(500, 0, 0)));
            Check("owner-accepts", body2.AddForce(Vector2.Zero) == PhysicsActionError2D.None);
            var peer = Scene.CreateGameObject("Peer3D");
            peer.Transform.Position = new(0, -1.5f, 2);
            peer.AddComponent<BoxCollider>();
            peer.AddComponent<Rigidbody>();
        }
        else
        {
            Check("follower-refused",
                body2.AddImpulse(new(50, 50)) == PhysicsActionError2D.NotAuthoritative &&
                body2.AddForce(new(500, 0)) == PhysicsActionError2D.NotAuthoritative &&
                body2.SetVelocity(new(5, 5), 90) == PhysicsActionError2D.NotAuthoritative);
            Check("owner-accepts", body3.AddForce(Vector3.Zero));
            var peer = Scene.CreateGameObject("Peer2D");
            peer.Transform.Position = new(0, 2.5f, 0);
            peer.AddComponent<Rigidbody2D>();
            peer.AddComponent<Collider2D>().HalfExtents = new(0.25f, 0.25f);
        }
    }

    // The managed planar actions on bodies that own their pose, and each typed refusal.
    private bool PlanarActions()
    {
        var floor = Scene.Find("Floor2D")!.Value;
        var ghost = Scene.Find("Ghost2D")!.Value;
        var body = ghost.GetComponent<Rigidbody2D>();
        bool ok = body.SetVelocity(new(2, 3), 90) == PhysicsActionError2D.None &&
            Vector2.Distance(body.LinearVelocity, new(2, 3)) < 1e-4f && MathF.Abs(body.AngularVelocity - 90) < 1e-3f;
        ok &= body.AddImpulse(new(1, 0)) == PhysicsActionError2D.None &&
            MathF.Abs(body.LinearVelocity.X - (2 + 1 / body.Mass)) < 1e-4f;
        ok &= body.AddImpulse(new(float.NaN, 0)) == PhysicsActionError2D.Refused;
        ok &= floor.GetComponent<Rigidbody2D>().AddImpulse(new(1, 0)) == PhysicsActionError2D.Refused;
        var unsynced = Scene.CreateGameObject("Unsynced2D").AddComponent<Rigidbody2D>();
        ok &= unsynced.AddForce(new(1, 0)) == PhysicsActionError2D.UnknownBody;
        ghost.Transform.PhysicsPoseOwner = PhysicsPoseOwner.Physics2D;
        ok &= ghost.Transform.PhysicsPoseOwner == PhysicsPoseOwner.Physics2D;
        return ok;
    }

    private float Distance2D(Vector2 origin, Vector2 direction) =>
        Scene.RaycastHit2D(origin, direction, 20) is { } hit && hit.HitObject?.Name == GameObject.Name ? hit.Distance : -1;

    private float Distance3D(Vector3 origin, Vector3 direction) =>
        Scene.RaycastHit(origin, direction, 20) is { } hit && hit.HitObject?.Name == GameObject.Name ? hit.Distance : -1;

    private void Report()
    {
        _reported = true;
        var p = Transform.Position;
        Check("undeflected", Vector3.Distance(p, _settled) < 0.05f && MathF.Abs(p.Z - 2) < 1e-5f);
        var peer = Scene.Find(_planar ? "Peer3D" : "Peer2D");
        // The peer rests on the follower: its centre is the two half heights above the actor.
        float rest = _planar ? 1.0f : 0.5f;
        float peerY = peer?.Transform.Position.Y ?? float.NaN;
        Check("peer-rests", MathF.Abs(peerY - p.Y - rest) < 0.05f);
        Check("typed-collisions",
            string.Join(",", _hit2D) == (_planar ? "Floor2D" : "Peer2D") &&
            string.Join(",", _hit3D) == (_planar ? "Peer3D" : "Floor3D"));
        Check("typed-triggers", string.Join(",", _in2D) == "Trigger2D" && string.Join(",", _in3D) == "Trigger3D");
        // A body of one dimension falls straight through a collider of the other at the same XY.
        float ghost2 = Scene.Find("Ghost2D")?.Transform.Position.Y ?? float.NaN;
        float ghost3 = Scene.Find("Ghost3D")?.Transform.Position.Y ?? float.NaN;
        Check("isolation", ghost2 < -20 && ghost3 < -20);
        Check("lifecycle", _awakes == 1 && _starts == 1);
        Check("actions", PlanarActions());
        Console.WriteLine($"D12 mixed contacts 2d=[{string.Join(",", _hit2D)}] 3d=[{string.Join(",", _hit3D)}] " +
            $"trigger2d=[{string.Join(",", _in2D)}] trigger3d=[{string.Join(",", _in3D)}] peerY={peerY:F5} ghosts={ghost2:F2},{ghost3:F2}");
        Console.WriteLine($"D12 mixed owner={(_planar ? "Physics2D" : "Auto3D")} id={GameObject.Id} entity={GameObject.Entity.Id} " +
            $"y={BitConverter.SingleToInt32Bits(p.Y):X8} checks={_checks} failed=[{string.Join(",", _failed)}] " +
            $"RESULT {(_failed.Count == 0 ? "PASS" : "FAIL")}");
    }
}
