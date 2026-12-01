using System;
using System.Numerics;
using Tallow;

namespace SuiteBaseline3D;

// D12c: drawing the mixed actor (snapping, camera grids, overlays) never writes the shared pose back, and the
// actor stays one object with both renderers and both bodies while a renderer is disabled.
public sealed class MixedRenderProbe : Script
{
    private const int ReportFrame = 30;
    private int _frame;
    private Vector3 _actor, _camera;
    private Quaternion _rotation;

    private Vector3 CameraPosition() =>
        Scene.Find("PixelCamera") is { } camera ? camera.Transform.Position : default;

    public override void Start()
    {
        _actor = Transform.Position;
        _rotation = Transform.Rotation;
        _camera = CameraPosition();
    }

    public override void LocalUpdate(float deltaTime)
    {
        if (++_frame != ReportFrame)
            return;
        bool pose = Transform.Position == _actor && Transform.Rotation == _rotation && Transform.LocalScale == Vector3.One;
        bool camera = CameraPosition() == _camera;
        bool composed = GameObject.GetComponent<SpriteRenderer>() != null && GameObject.GetComponent<MeshRenderer>() != null &&
            GameObject.GetComponent<Rigidbody2D>() != null && GameObject.GetComponent<Rigidbody>() != null;
        Console.WriteLine($"D12c render RESULT {(pose && camera && composed ? "PASS" : "FAIL")} pose={pose} camera={camera} " +
            $"composed={composed} actor=({_actor.X:R},{_actor.Y:R},{_actor.Z:R}) view=({_camera.X:R},{_camera.Y:R},{_camera.Z:R})");
    }
}
