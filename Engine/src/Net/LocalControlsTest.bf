using System;

namespace Tallow;

/// --look-test: a view turns exactly as far as the mouse moved, whatever the frame rate.
static class LocalControlsTest
{
	public static int Run()
	{
		int failed = 0;
		// More frames than ticks (one tick every fourth frame), as many, and fewer.
		for (let ticksPerFrame in float[](0.25f, 1, 2, 3))
		{
			const int Frames = 40;
			float own = 0, ownPitch = 0, held = 0, ticks = 0;
			LocalControls.Yaw = 0;
			for (int frame = 1; frame <= Frames; frame++)
			{
				Input.SimulateStep();
				Input.SimulateMouseDelta(.(10, 0));
				Input.SimulateMouseButton(1, frame > Frames / 2);
				Input.SimulateEnd();
				Time.FrameCount++;
				LocalControls.BeginFrame();
				NetInput input = default;
				ticks += ticksPerFrame;
				while (ticks >= 1)
				{
					LocalControls.Read(ref input);
					LocalControls.Read(ref input, ref own, ref ownPitch);
					held += LocalControls.TickLook(true).x;
					LocalControls.EndTick();
					ticks--;
				}
				LocalControls.Read(ref input); // the frame's own controls
			}
			let turned = Frames * 10 * 0.15f;
			if (Math.Abs(LocalControls.Yaw - turned) > 0.01f || Math.Abs(own - turned) > 0.01f || Math.Abs(held - Frames * 10 / 2) > 0.01f)
			{
				failed++;
				Console.WriteLine(scope $"FAIL {ticksPerFrame} ticks a frame: the mouse asked for {turned} degrees; a player turned {LocalControls.Yaw}, an object with its own look {own}; {held} of {Frames * 10 / 2} pixels came with the button held");
			}
		}
		Console.WriteLine(scope $"Look RESULT {(failed == 0 ? "PASS" : "FAIL")}");
		return failed == 0 ? 0 : 1;
	}
}
