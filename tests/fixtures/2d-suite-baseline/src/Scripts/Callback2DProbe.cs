using System;
using System.Numerics;
using Tallow;

namespace SuiteBaseline3D;

// D3c: observes the managed planar callback surface. Each instance records what it is told and whether
// a callback arrived from the wrong physics dimension; one script class implements both families.
public sealed class Callback2DListener : Script
{
    public static int WrongDimension;

    private bool _is3D;

    public int CollisionEnter2D, CollisionStay2D, CollisionExit2D;
    public int TriggerEnter2D, TriggerStay2D, TriggerExit2D;
    public int CollisionEnter3D, CollisionStay3D, CollisionExit3D;
    public Vector2 LastPoint2D, LastNormal2D;
    public float LastImpulse2D;
    public GameObject? LastOther2D;
    public bool DestroyOtherOnEnter2D;

    public void Mark3D() => _is3D = true;

    public override void OnCollisionEnter2D(Collision2D collision)
    {
        if (_is3D) WrongDimension++;
        CollisionEnter2D++;
        LastOther2D = collision.GameObject;
        LastPoint2D = collision.Point;
        LastNormal2D = collision.Normal;
        LastImpulse2D = collision.Impulse;
        if (DestroyOtherOnEnter2D && collision.GameObject.IsValid)
        {
            DestroyOtherOnEnter2D = false;
            collision.GameObject.Destroy();
        }
    }
    public override void OnCollisionStay2D(Collision2D collision) { if (_is3D) WrongDimension++; CollisionStay2D++; }
    public override void OnCollisionExit2D(Collision2D collision) { if (_is3D) WrongDimension++; CollisionExit2D++; }
    public override void OnTriggerEnter2D(GameObject other) { if (_is3D) WrongDimension++; TriggerEnter2D++; }
    public override void OnTriggerStay2D(GameObject other) { if (_is3D) WrongDimension++; TriggerStay2D++; }
    public override void OnTriggerExit2D(GameObject other) { if (_is3D) WrongDimension++; TriggerExit2D++; }
    public override void OnCollisionEnter(Collision collision) { if (!_is3D) WrongDimension++; CollisionEnter3D++; }
    public override void OnCollisionStay(Collision collision) { if (!_is3D) WrongDimension++; CollisionStay3D++; }
    public override void OnCollisionExit(Collision collision) { if (!_is3D) WrongDimension++; CollisionExit3D++; }
}

// Builds planar and 3D bodies from code, then grades the callbacks after enough fixed ticks.
public sealed class Callback2DDriver : Script
{
    private Callback2DListener? _floor, _ball, _triggerBall, _box3D, _destroyFloor;
    private GameObject? _destroyBall;
    private int _ticks;
    private bool _graded;

    private GameObject Make2D(string name, Vector3 position, PhysicsMotion motion, Vector2 halfExtents, bool trigger = false)
    {
        var obj = Scene.CreateGameObject(name);
        obj.Transform.Position = position;
        var body = obj.AddComponent<Rigidbody2D>();
        body.BodyType = motion;
        var collider = obj.AddComponent<Collider2D>();
        collider.HalfExtents = halfExtents;
        collider.IsTrigger = trigger;
        return obj;
    }

    private GameObject MakeBall2D(string name, Vector3 position, float radius)
    {
        var obj = Scene.CreateGameObject(name);
        obj.Transform.Position = position;
        var body = obj.AddComponent<Rigidbody2D>();
        body.BodyType = PhysicsMotion.Dynamic;
        var collider = obj.AddComponent<Collider2D>();
        collider.Shape = PhysicsShape2D.Circle;
        collider.Radius = radius;
        return obj;
    }

    private GameObject Make3D(string name, Vector3 position, Vector3 size, bool dynamic)
    {
        var obj = Scene.CreateGameObject(name);
        obj.Transform.Position = position;
        if (dynamic)
            obj.AddComponent<Rigidbody>();
        var box = obj.AddComponent<BoxCollider>();
        box.Size = size;
        return obj;
    }

    public override void Start()
    {
        Callback2DListener.WrongDimension = 0;
        _floor = Make2D("D3c floor 2D", new Vector3(0, -0.5f, 0), PhysicsMotion.Static, new Vector2(4, 0.5f))
            .AddComponent<Callback2DListener>();
        _ball = MakeBall2D("D3c ball 2D", new Vector3(0, 3, 0), 0.25f).AddComponent<Callback2DListener>();

        Make2D("D3c trigger 2D", new Vector3(8, 1.8f, 0), PhysicsMotion.Static, new Vector2(1, 0.2f), true);
        Make2D("D3c trigger floor 2D", new Vector3(8, -0.5f, 0), PhysicsMotion.Static, new Vector2(1.5f, 0.5f));
        _triggerBall = MakeBall2D("D3c trigger ball 2D", new Vector3(8, 3, 0), 0.25f).AddComponent<Callback2DListener>();

        Make3D("D3c floor 3D", new Vector3(16, -0.5f, 0), new Vector3(4, 1, 4), false);
        _box3D = Make3D("D3c box 3D", new Vector3(16, 3, 0), new Vector3(1, 1, 1), true).AddComponent<Callback2DListener>();
        _box3D.Mark3D();

        _destroyFloor = Make2D("D3c destroy floor 2D", new Vector3(24, -0.5f, 0), PhysicsMotion.Static, new Vector2(4, 0.5f))
            .AddComponent<Callback2DListener>();
        _destroyFloor.DestroyOtherOnEnter2D = true;
        var destroyBall = MakeBall2D("D3c destroy ball 2D", new Vector3(24, 3, 0), 0.25f);
        destroyBall.AddComponent<Callback2DListener>();
        _destroyBall = destroyBall;
    }

    public override void FixedUpdate(float deltaTime)
    {
        _ticks++;
        if (_ticks < 200 || _graded)
            return;
        _graded = true;
        bool ok = _floor!.CollisionEnter2D == 1 && _floor.CollisionStay2D > 0 &&
            _ball!.CollisionEnter2D == 1 && _ball.CollisionStay2D > 0 &&
            _ball.CollisionEnter3D == 0 && _floor.CollisionEnter3D == 0 &&
            _ball.LastNormal2D.Y > 0.9f && float.IsFinite(_ball.LastImpulse2D) && _ball.LastImpulse2D >= 0 &&
            _ball.LastOther2D != null &&
            _triggerBall!.TriggerEnter2D == 1 && _triggerBall.TriggerStay2D > 0 &&
            _triggerBall.TriggerExit2D == 1 && _triggerBall.CollisionEnter2D == 1 &&
            _box3D!.CollisionEnter3D == 1 && _box3D.CollisionEnter2D == 0 &&
            Callback2DListener.WrongDimension == 0 &&
            _destroyFloor.CollisionEnter2D == 1 && !_destroyBall!.Value.IsValid;
        Console.WriteLine($"D3c managed RESULT {(ok ? "PASS" : "FAIL")} " +
            $"floor={_floor.CollisionEnter2D}/{_floor.CollisionStay2D} ball={_ball.CollisionEnter2D}/{_ball.CollisionStay2D} " +
            $"trigger={_triggerBall.TriggerEnter2D}/{_triggerBall.TriggerStay2D}/{_triggerBall.TriggerExit2D} " +
            $"fall={_triggerBall.CollisionEnter2D} box3d={_box3D.CollisionEnter3D}/{_box3D.CollisionEnter2D} " +
            $"wrong={Callback2DListener.WrongDimension} destroy={_destroyFloor.CollisionEnter2D}/{_destroyBall?.IsValid} " +
            $"normal={_ball.LastNormal2D.Y:F3} impulse={_ball.LastImpulse2D:F3}");
    }
}
