using System;
using System.Collections.Generic;
using Tallow;

namespace SuiteBaseline3D;

// D10: observes the managed Animator2D surface. It adds the components from code, plays a clip that does not
// repeat, and grades the events and state it is told about.
public sealed class Animator2DProbe : Script
{
    private readonly List<AnimationEvent> _events = new();
    private bool _frameShownAtEvent = true;
    private bool _graded;
    private int _updates;

    public override void Start()
    {
        GameObject.AddComponent<SpriteRenderer>();
        var animator = GameObject.AddComponent<Animator2D>();
        animator.Clips = "Clips/blink.tanim2d";
    }

    public override void OnAnimationEvent(AnimationEvent animationEvent)
    {
        _events.Add(animationEvent);
        _frameShownAtEvent &= GameObject.GetComponent<Animator2D>().CurrentFrame >= animationEvent.Frame;
    }

    public override void FixedUpdate(float deltaTime)
    {
        if (_graded) return;
        var animator = GameObject.GetComponent<Animator2D>();
        _updates++;
        if (!animator.IsFinished && _updates < 100000) return;
        _graded = true;
        string seen = string.Join(";", _events.ConvertAll(e => $"{e.Frame}:{e.Name}:{e.Value}:{e.Clip}"));
        bool ok = seen == "0:open:1:blink;1:shut:2.5:blink;2:open again:3:blink" && _frameShownAtEvent &&
            animator.IsFinished && animator.CurrentFrame == 2 && animator.CurrentClip == "blink" &&
            animator.CurrentState == "" && !animator.IsInTransition && animator.HasClip("blink") &&
            !animator.HasClip("missing") && MathF.Abs(animator.NormalizedTime - 1) < 0.001f &&
            MathF.Abs(animator.StateTime - 0.15f) < 0.001f;
        animator.Seek(0);
        ok &= animator.CurrentFrame == 0 && !animator.IsFinished && _events.Count == 3;
        Console.WriteLine($"D10 managed RESULT {(ok ? "PASS" : "FAIL")} events=\"{seen}\" time={animator.StateTime}");
    }
}
