using System;
using System.Linq;
using System.Numerics;
using Tallow;

namespace SuiteBaseline3D;

// Deliberately observes the shared gameplay surface used by later mixed-scene fixtures.
public sealed class BaselineProbe : Script
{
    private float elapsed;
    private bool reported, contact, entered, exited;
    private int starts;
    public override void Start()
    {
        starts++;
        Console.WriteLine($"D1 START y={Transform.Position.Y:F4}");
        Console.WriteLine($"D3b5 managed-authoring RESULT {(ManagedAuthoring() ? "PASS" : "FAIL")}");
    }

    // The 2D authoring handles are usable from C#: add, edit, read back and diagnose.
    private bool ManagedAuthoring()
    {
        GameObject probe;
        try
        {
            probe = Scene.CreateGameObject("D3b5ManagedProbe");
        }
        catch (Exception e)
        {
            Console.WriteLine($"D3b5 managed-authoring ERROR {e.Message}");
            return false;
        }
        try
        {
            var body = probe.AddComponent<Rigidbody2D>();
            body.BodyType = PhysicsMotion.Dynamic;
            body.Mass = 2.5f;
            var collider = probe.AddComponent<Collider2D>();
            collider.Shape = PhysicsShape2D.Circle;
            collider.Radius = 0.75f;
            var joint = probe.AddComponent<Joint2D>();
            joint.Kind = PhysicsJointKind2D.Hinge;
            var readBody = probe.GetComponent<Rigidbody2D>();
            var readCollider = probe.GetComponent<Collider2D>();
            var readJoint = probe.GetComponent<Joint2D>();
            readBody.Mass = float.NaN;
            bool invalid = readBody.ValidationError == PhysicsAuthoringError2D.InvalidMass;
            readBody.Mass = 2.5f;
            return body.IsValid && collider.IsValid && joint.IsValid &&
                readBody.IsValid && readCollider.IsValid && readJoint.IsValid &&
                readBody.BodyType == PhysicsMotion.Dynamic &&
                Math.Abs(readBody.Mass - 2.5f) < 1e-6f &&
                readCollider.Shape == PhysicsShape2D.Circle &&
                Math.Abs(readCollider.Radius - 0.75f) < 1e-6f &&
                readJoint.Kind == PhysicsJointKind2D.Hinge &&
                body.ValidationError == PhysicsAuthoringError2D.None &&
                collider.ValidationError == PhysicsAuthoringError2D.None &&
                joint.ValidationError == PhysicsAuthoringError2D.None &&
                invalid && body.SimulationStatus == PhysicsAuthoringError2D.SynchronizationPending;
        }
        catch (Exception e)
        {
            Console.WriteLine($"D3b5 managed-authoring ERROR {e.Message}");
            return false;
        }
        finally
        {
            probe.Destroy();
        }
    }
    public override void OnCollisionEnter(Collision collision)
    {
        contact |= collision.GameObject.Name == "Ground";
        Console.WriteLine($"D1 COLLISION {collision.GameObject.Name}");
    }
    public override void OnTriggerEnter(GameObject other)
    {
        entered |= other.Name == "Trigger";
        Console.WriteLine($"D1 TRIGGER ENTER {other.Name}");
    }
    public override void OnTriggerExit(GameObject other)
    {
        exited |= other.Name == "Trigger";
        Console.WriteLine($"D1 TRIGGER EXIT {other.Name}");
    }
    public override void FixedUpdate(float deltaTime)
    {
        elapsed += deltaTime;
        if (reported || elapsed < 3f) return;
        reported = true;
        float y = Transform.Position.Y;
        bool ray = Scene.RaycastAll(new Vector3(4, 5, 0), -Vector3.UnitY, 10)
            .Any(hit => hit.HitObject?.Name == "Ground");
        var marker = Scene.Find("ChildMarker");
        bool hierarchy = marker.HasValue && Vector3.Distance(marker.Value.Transform.Position,
            new Vector3(3, 1.5f, 0)) < 0.001f;
        bool pass = starts == 1 && y > 0.45f && y < 0.55f && contact && entered && exited && ray && hierarchy;
        Console.WriteLine($"D1 RESULT {(pass ? "PASS" : "FAIL")} y={y:F4} contact={contact} enter={entered} exit={exited} ray={ray} hierarchy={hierarchy} starts={starts}");
    }
    public override void OnDestroy() => Console.WriteLine("D1 DESTROY");
}
