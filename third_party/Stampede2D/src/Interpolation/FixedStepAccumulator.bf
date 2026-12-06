using System;
using Stampede2D.Globals;

namespace Stampede2D;

// Host-side fixed-step clock for callers that drive Step() from a render loop.
// It is not world state: never hashed or snapshotted.
//
//   int32 steps = clock.Advance(frameSeconds);
//   for (int i < steps)
//       world.Step(clock.stepTime);
//   world.GetInterpolatedPose(id, clock.Alpha, out pose);
public struct FixedStepAccumulator
{
	public readonly float stepTime;
	public readonly int32 maxSteps;
	private float accumulated;

	public this(float stepTime = PhysicsSettings.DeltaTime, int32 maxSteps = 8)
	{
		this.stepTime = stepTime > 0.0f ? stepTime : PhysicsSettings.DeltaTime;
		this.maxSteps = Math.Max(maxSteps, 1);
		accumulated = 0.0f;
	}

	// How far the render time is between the last two steps, in [0, 1).
	public float Alpha => accumulated / stepTime;

	// Adds a frame and returns how many steps are due. Time beyond maxSteps is
	// dropped, so a stall slows the game down instead of spiralling.
	public int32 Advance(float frameSeconds) mut
	{
		// Written as !(>) so NaN is ignored too.
		if (!(frameSeconds > 0.0f))
			return 0;
		accumulated += Math.Min(frameSeconds, (float)PhysicsSettings.MaxFrameTime);

		int32 steps = 0;
		while (accumulated >= stepTime && steps < maxSteps)
		{
			accumulated -= stepTime;
			steps++;
		}
		if (accumulated >= stepTime)
			accumulated %= stepTime;
		return steps;
	}

	public void Reset() mut
	{
		accumulated = 0.0f;
	}
}
