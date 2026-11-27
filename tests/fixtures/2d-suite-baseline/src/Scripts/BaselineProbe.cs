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
