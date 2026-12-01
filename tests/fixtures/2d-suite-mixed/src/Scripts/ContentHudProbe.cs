using System;
using System.Collections.Generic;
using Tallow;

namespace SuiteBaseline3D;

// D12d: the shared interface. The button's click handler plays the sound; a click needs a window, so a
// run without one reports NOT-RUN.
public sealed class ContentHudProbe : Script
{
    private const int ReportTick = 420;
    private readonly List<string> _failed = new();
    private int _tick, _clicks, _clickTick, _checks;

    public void OnPlaySound()
    {
        _clicks++;
        _clickTick = _tick;
        GameObject.GetComponent<AudioSource>().Play();
        if (GameObject.GetComponent<UIDocument>().Find("status") is { } status)
            status.Text = $"Played {_clicks}";
    }

    private void Check(string name, bool passed, string detail = "")
    {
        _checks++;
        if (passed)
            return;
        _failed.Add(name);
        Console.WriteLine($"D12d ui FAIL {name} tick={_tick} {detail}");
    }

    public override void FixedUpdate(float deltaTime)
    {
        _tick++;
        var source = GameObject.GetComponent<AudioSource>();
        if (_clicks > 0 && _tick == _clickTick + 15)
        {
            var document = GameObject.GetComponent<UIDocument>();
            string? status = document.Find("status")?.Text;
            Check("image-element", document.Find("art") is not null);
            Check("status", status == "Played 1", status ?? "missing");
            Check("button-sound", source.IsPlaying && MathF.Abs(source.Length - 1) < 0.01f, $"length={source.Length}");
        }
        if (_tick != ReportTick)
            return;
        if (_clicks == 0)
        {
            Console.WriteLine("D12d ui NOT-RUN no click (needs a window and the scripted controller presses)");
            return;
        }
        Check("one-click", _clicks == 1, $"clicks={_clicks}");
        Check("hero-sound", ContentHeroProbe.HopSound);
        Console.WriteLine($"D12d ui RESULT {(_failed.Count == 0 ? "PASS" : "FAIL")} checks={_checks} failed=[{string.Join(",", _failed)}]");
    }
}
