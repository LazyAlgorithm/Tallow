using System;
using System.Collections.Generic;
using System.Numerics;
using Tallow;

namespace SuiteBaseline3D;

// D11a: observes the managed Skeleton2D surface. A clip that does not repeat raises an arm; the probe grades its
// events and the posed bones, then poses the arm itself.
public sealed class Skeleton2DProbe : Script
{
    private readonly List<AnimationEvent> _events = new();
    private bool _graded;
    private int _updates;

    public override void Start()
    {
        var skeleton = GameObject.AddComponent<Skeleton2D>();
        skeleton.Rig = "Rigs/arm.trig2d";
        var animator = GameObject.AddComponent<Animator2D>();
        animator.Clips = "Clips/raise.tmotion2d";
    }

    public override void OnAnimationEvent(AnimationEvent animationEvent) => _events.Add(animationEvent);

    public override void FixedUpdate(float deltaTime)
    {
        if (_graded) return;
        var animator = GameObject.GetComponent<Animator2D>();
        _updates++;
        if (!animator.IsFinished && _updates < 100000) return;
        _graded = true;
        var skeleton = GameObject.GetComponent<Skeleton2D>();
        string seen = string.Join(";", _events.ConvertAll(e => $"{e.Frame}:{e.Name}:{e.Value}:{e.Clip}"));
        var failed = new List<string>();
        void Check(bool ok, string what) { if (!ok) failed.Add(what); }
        bool Lower(float x, float y) =>
            skeleton.TryGetBonePosition("lower", out Vector2 at) && Vector2.Distance(at, new Vector2(x, y)) < 0.01f;

        Check(seen == "-1:half:1:raise;-1:up:2:raise" && animator.CurrentFrame == -1 && animator.CurrentClip == "raise", "events");
        Check(Lower(0, 50), "animated");
        Check(skeleton.SetBoneRotation("upper", 0) && Lower(50, 0), "rotation");
        Check(skeleton.ResetBone("upper") && !skeleton.ResetBone("upper") && Lower(0, 50), "reset bone");
        Check(skeleton.SetBonePosition("root", new Vector2(10, 0)) && Lower(10, 50), "position");
        Check(skeleton.SetBoneScale("upper", new Vector2(2, 1)) && Lower(10, 100), "scale");
        skeleton.ResetPose();
        Check(Lower(0, 50), "reset pose");
        Check(skeleton.TryGetBoneWorldPosition("lower", out Vector3 world) &&
            Vector3.Distance(world, new Vector3(0, 0.5f, 0)) < 0.001f, "world position");
        Check(Vector2.Distance(skeleton.WorldToRig(world), new Vector2(0, 50)) < 0.01f, "world to rig");
        Check(skeleton.SetIKTarget("arm", new Vector2(100, 0)) && skeleton.SetConstraintWeight("arm", 1) &&
            Lower(50, 0), "ik");
        Check(skeleton.ClearIKTarget("arm"), "clear ik");
        skeleton.ResetPose();
        Check(skeleton.SetAttachment("arm", "") && skeleton.ResetAttachment("arm") && skeleton.MoveSlot("arm", 0), "slots");
        skeleton.ResetDrawOrder();
        Check(!skeleton.SetBoneRotation("none", 0) && !skeleton.TryGetBonePosition("none", out _) &&
            !skeleton.TryGetBoneWorldPosition("none", out _) && !skeleton.SetIKTarget("none", default), "unknown names");
        Console.WriteLine($"D11a managed RESULT {(failed.Count == 0 ? "PASS" : "FAIL")} events=\"{seen}\" failed=\"{string.Join(",", failed)}\"");
    }
}
