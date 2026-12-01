using System;
using System.Collections.Generic;
using System.Numerics;
using Tallow;

namespace SuiteBaseline3D;

// D12a: run-time ownership switches, teleports, parenting and invalid planar frames on the same-entity
// actor. Both bodies are gravity free, so every observed motion has exactly one commanded cause.
// Each tick first observes what the previous tick's physics committed, then issues the next command.
public sealed class MixedRuntimeProbe : Script
{
    private const float Dt = 1f / 60f, Near = 1e-4f;
    private readonly List<string> _failed = new();
    private int _tick, _checks, _moving;
    private Vector3 _last, _step, _hold, _local;
    private Quaternion _tilt;
    private Transform _parent = null!;

    private Rigidbody2D Body2 => GameObject.GetComponent<Rigidbody2D>();
    private Rigidbody Body3 => GameObject.GetComponent<Rigidbody>();

    private void Drive3(Vector3 velocity)
    {
        var body = Body3;
        body.Velocity = velocity;
    }

    public override void Start() => _parent = Scene.Find("Carrier")!.Value.Transform;

    private void Check(string name, bool passed, string detail = "")
    {
        _checks++;
        if (passed)
            return;
        _failed.Add($"{name}@{_tick}");
        Console.WriteLine($"D12a runtime FAIL {name} tick={_tick} {detail}");
    }

    private static bool Same(Vector3 a, Vector3 b, float tolerance = Near) => Vector3.Distance(a, b) <= tolerance;
    private static bool Same(Quaternion a, Quaternion b) => MathF.Abs(Quaternion.Dot(a, b)) >= 1 - 1e-5f;

    private string Where() => $"pos={Transform.Position} local={Transform.LocalPosition} " +
        $"resolved={Transform.ResolvedPhysicsPoseOwner} status2d={GameObject.GetComponent<Collider2D>().SimulationStatus} " +
        $"v2={Body2.LinearVelocity} v3={Body3.Velocity}";

    private void Resolved(string name, PhysicsPoseSource source) =>
        Check(name, Transform.ResolvedPhysicsPoseOwner == source, Where());

    private void At(string name, Vector3 expected) =>
        Check(name, Same(Transform.Position, expected), $"expected={expected} {Where()}");

    // Both worlds' colliders are where the shared pose says, seen along the object's planar right axis.
    private void Followed(string name, float degrees = 0)
    {
        var p = Transform.Position;
        float radians = degrees * MathF.PI / 180f;
        var right = new Vector2(MathF.Cos(radians), MathF.Sin(radians));
        var hit2 = Scene.RaycastHit2D(new Vector2(p.X, p.Y) - right * 3, right, 5);
        var hit3 = Scene.RaycastHit(p - new Vector3(right.X, right.Y, 0) * 3, new Vector3(right.X, right.Y, 0), 5);
        Check(name + "-2d", hit2 is { } a && a.HitObject?.Name == GameObject.Name && MathF.Abs(a.Distance - 2.5f) <= 1e-3f,
            $"hit={hit2?.HitObject?.Name} distance={hit2?.Distance} {Where()}");
        Check(name + "-3d", hit3 is { } b && b.HitObject?.Name == GameObject.Name && MathF.Abs(b.Distance - 2.5f) <= 1e-3f,
            $"hit={hit3?.HitObject?.Name} distance={hit3?.Distance} {Where()}");
    }

    // Which bodies accept gameplay pushes (a zero force changes nothing).
    private void Accepts(string name, bool planar, bool spatial)
    {
        var expected = planar ? PhysicsActionError2D.None : PhysicsActionError2D.NotAuthoritative;
        var actual2 = Body2.AddForce(Vector2.Zero);
        bool actual3 = Body3.AddForce(Vector3.Zero);
        Check(name, actual2 == expected && actual3 == spatial, $"2d={actual2} 3d={actual3} {Where()}");
    }

    // The next `ticks` observations each advance by exactly one velocity step: one FixedUpdate and one
    // pose commit per physics tick, with no repeated, skipped or doubled motion.
    private void Move(Vector3 velocity, int ticks)
    {
        _step = velocity * Dt;
        _moving = ticks;
    }

    // An invalid planar frame: diagnosed, no solver writes the pose, and no silent move to the 3D owner.
    private void Refused(string name, PhysicsAuthoringError2D expected)
    {
        var status = GameObject.GetComponent<Collider2D>().SimulationStatus;
        Check(name + "-diagnosed", status == expected, $"status={status} {Where()}");
        Resolved(name + "-frozen", PhysicsPoseSource.Transform);
        Check(name + "-untouched", Same(Transform.LocalPosition, _local) && Same(Transform.LocalRotation, _tilt),
            $"expected={_local} {Where()}");
        var p = Transform.Position;
        var hit = Scene.RaycastHit2D(new Vector2(p.X - 3, p.Y), Vector2.UnitX, 5);
        Check(name + "-no-collider", hit?.HitObject?.Name != GameObject.Name, Where());
    }

    private void Recovered(string name, float degrees = 0)
    {
        var status = GameObject.GetComponent<Collider2D>().SimulationStatus;
        Check(name + "-status", status == PhysicsAuthoringError2D.Synchronized, $"status={status} {Where()}");
        Resolved(name + "-owner", PhysicsPoseSource.Physics2D);
        Followed(name, degrees);
    }

    public override void FixedUpdate(float deltaTime)
    {
        _tick++;
        if (_moving > 0)
        {
            _moving--;
            Check("one-step", Same(Transform.Position - _last, _step), $"delta={Transform.Position - _last} expected={_step} {Where()}");
        }
        Run();
        _last = Transform.Position;
    }

    private void Run()
    {
        switch (_tick)
        {
            // Auto resolves to the 3D body; the planar body follows.
            case 3: Resolved("auto-owner", PhysicsPoseSource.Physics3D); Accepts("auto-actions", false, true); Followed("auto"); break;
            case 5: Drive3(new(1, 0, 0)); Move(new(1, 0, 0), 10); break;

            // Switch to the planar owner while moving: the pose stays and neither body keeps follower velocity.
            case 15: _hold = Transform.Position; Transform.PhysicsPoseOwner = PhysicsPoseOwner.Physics2D; break;
            case 16:
                Resolved("to2d-owner", PhysicsPoseSource.Physics2D); At("to2d-held", _hold);
                Accepts("to2d-actions", true, false);
                Check("to2d-zeroed", Body2.LinearVelocity.Length() <= Near, Where()); break;
            case 24: At("to2d-rest", _hold); Followed("to2d"); break;
            case 25: Check("to2d-set", Body2.SetVelocity(new(1, 0)) == PhysicsActionError2D.None); Move(new(1, 0, 0), 10); break;

            // Teleport under the planar owner: velocity retained, Z carried.
            case 35: Transform.Position = new(4, 5, 7); break;
            case 36:
                At("teleport2d", new(4 + Dt, 5, 7));
                Check("teleport2d-velocity", Vector2.Distance(Body2.LinearVelocity, new(1, 0)) <= Near, Where());
                Followed("teleport2d"); Move(new(1, 0, 0), 8); break;
            case 45: Body2.SetVelocity(Vector2.Zero); break;

            case 46: _hold = Transform.Position; Transform.PhysicsPoseOwner = PhysicsPoseOwner.Physics3D; break;
            case 47:
                Resolved("to3d-owner", PhysicsPoseSource.Physics3D); At("to3d-held", _hold);
                Accepts("to3d-actions", false, true);
                Check("to3d-zeroed", Body3.Velocity.Length() <= Near, Where()); break;
            case 54: At("to3d-rest", _hold); Followed("to3d"); break;
            case 55: Drive3(new(0, 1, 0)); Move(new(0, 1, 0), 5); break;
            case 60: Transform.Position = new(4, 5, 7); break;
            case 61:
                At("teleport3d", new(4, 5 + Dt, 7));
                Check("teleport3d-velocity", Same(Body3.Velocity, new(0, 1, 0)), Where());
                Followed("teleport3d"); Move(new(0, 1, 0), 3); break;

            // Transform ownership: both bodies follow gameplay writes.
            case 65: Drive3(Vector3.Zero); break;
            case 66: _hold = Transform.Position; Transform.PhysicsPoseOwner = PhysicsPoseOwner.Transform; break;
            case 67: Resolved("transform-owner", PhysicsPoseSource.Transform); At("transform-held", _hold); Accepts("transform-actions", false, false); break;
            case 68: Transform.Position = new(2, 4, 7); break;
            case 69: At("transform-write", new(2, 4, 7)); Followed("transform"); Move(Vector3.Zero, 5); break;

            case 75: Transform.PhysicsPoseOwner = PhysicsPoseOwner.Physics2D; break;
            case 77: Resolved("back2d-owner", PhysicsPoseSource.Physics2D); At("back2d-held", new(2, 4, 7)); break;

            // Parenting keeps the world pose; a moved parent is applied exactly once.
            case 80: Check("parent", GameObject.SetParent(_parent.GameObject, true)); break;
            case 81: At("parented", new(2, 4, 7)); Check("parented-local", Same(Transform.LocalPosition, new(-3, 3, 7)), Where()); break;
            case 85: _parent.Position = new(7, -2, 0); break;
            case 86:
                At("parent-moved", new(4, 1, 7));
                Check("parent-moved-local", Same(Transform.LocalPosition, new(-3, 3, 7)), Where());
                Followed("parent-moved"); Move(Vector3.Zero, 4); break;
            case 90: Body2.SetVelocity(new(1, 0)); Move(new(1, 0, 0), 10); break;
            case 100:
                Check("parented-motion", Same(_parent.Position, new(7, -2, 0)) &&
                    Same(Transform.LocalPosition, Transform.Position - new Vector3(7, -2, 0)), Where());
                Body2.SetVelocity(Vector2.Zero); break;
            // A parent turned in the plane stays a valid planar frame.
            case 102: _local = Transform.LocalPosition; _parent.Rotation = Quaternion.CreateFromAxisAngle(Vector3.UnitZ, MathF.PI / 6); break;
            case 104:
                Recovered("parent-turned", 30);
                At("parent-turned-pose", _parent.Position + Vector3.Transform(_local, _parent.Rotation));
                Move(Vector3.Zero, 5); break;

            // Tilted parent.
            case 110:
                _local = Transform.LocalPosition; _tilt = Transform.LocalRotation;
                _parent.Rotation = Quaternion.CreateFromAxisAngle(Vector3.UnitX, MathF.PI / 9); break;
            case 112: case 116: Refused("parent-tilted", PhysicsAuthoringError2D.UnsupportedFrame); break;
            case 117: _parent.Rotation = Quaternion.Identity; break;
            case 119: Recovered("parent-tilt-restored"); break;

            // Sheared: a turned child under a nonuniformly scaled parent.
            case 122:
                _local = Transform.LocalPosition; _tilt = Quaternion.CreateFromAxisAngle(Vector3.UnitZ, MathF.PI / 6);
                _parent.LocalScale = new(2, 1, 1); Transform.LocalRotation = _tilt; break;
            case 124: Refused("parent-sheared", PhysicsAuthoringError2D.UnsupportedFrame); break;
            case 126: _parent.LocalScale = Vector3.One; Transform.LocalRotation = _tilt = Quaternion.Identity; break;
            case 128: Recovered("parent-shear-restored"); _hold = Transform.Position; break;

            // Singular parent.
            case 130: _local = Transform.LocalPosition; _tilt = Transform.LocalRotation; _parent.LocalScale = new(0, 1, 1); break;
            case 132: Refused("parent-singular", PhysicsAuthoringError2D.InvalidParent); break;
            case 134: _parent.LocalScale = Vector3.One; break;
            case 136: Recovered("parent-singular-restored"); At("parent-singular-pose", _hold); break;

            case 138: _hold = Transform.Position; Check("unparent", GameObject.SetParent(null, true)); break;
            case 139:
                At("unparented", _hold); Check("unparented-local", Same(Transform.LocalPosition, _hold), Where());
                Followed("unparented"); break;
            case 140: Body2.SetVelocity(new(1, 0)); Move(new(1, 0, 0), 5); break;
            case 145: Body2.SetVelocity(Vector2.Zero); break;

            // Off-plane tilt of the actor itself: the planar collider is refused and the tilt is never flattened.
            case 150:
                _local = Transform.LocalPosition;
                _tilt = Transform.LocalRotation = Quaternion.CreateFromAxisAngle(Vector3.UnitX, MathF.PI / 9); break;
            case 152: case 155: Refused("tilted", PhysicsAuthoringError2D.UnsupportedFrame); break;
            case 156: Transform.PhysicsPoseOwner = PhysicsPoseOwner.Auto; break;
            case 157: Resolved("tilted-auto-owner", PhysicsPoseSource.Physics3D); Drive3(new(1, 0, 0)); Move(new(1, 0, 0), 6); break;
            case 163:
                Check("tilted-kept", Same(Transform.Rotation, _tilt) && MathF.Abs(Transform.Position.Z - 7) <= 1e-5f,
                    $"rotation={Transform.Rotation} {Where()}");
                Drive3(Vector3.Zero); break;
            case 166: Transform.Rotation = Quaternion.Identity; break;
            case 168: Followed("tilt-restored"); break;
            case 170: _hold = Transform.Position; Transform.PhysicsPoseOwner = PhysicsPoseOwner.Physics2D; break;
            case 172: Recovered("final"); At("final-held", _hold); break;

            case 175:
                Console.WriteLine($"D12a runtime id={GameObject.Id} entity={GameObject.Entity.Id} pos={Transform.Position.X:F4}," +
                    $"{Transform.Position.Y:F4},{Transform.Position.Z:F4} checks={_checks} failed=[{string.Join(",", _failed)}] " +
                    $"RESULT {(_failed.Count == 0 ? "PASS" : "FAIL")}");
                break;
        }
    }
}
