using System;
using Stampede2D.Bodies;
using Stampede2D.Collision;
using Stampede2D.Globals;

namespace Stampede2D;

// Opt-in per dynamic body. A snapped body resting on a kinematic platform (or on
// another snapped body that is) takes every change of the platform's velocity, so
// the platform behaves like still ground: starting and stopping move it neither
// forward nor back. Pushes, friction and gravity still act on it as usual.
extension PhysicsWorld
{
	// Cosine of the steepest support that counts as resting on it.
	private const float SnapSupportCos = 0.7f;

	public bool SetSnapToPlatform(BodyId id, bool snap)
	{
		using (syncMonitor.Enter())
		{
			if (!storage.IsValid(id))
				return CheckBodySetting(false, id);
			var extra = ref storage.extras[(int)id.index];
			extra.snapToPlatform = snap;
			if (!snap)
			{
				extra.platform = default;
				extra.platformVelocity = .Zero;
			}
			return true;
		}
	}

	// False for a stale handle.
	public bool IsSnapToPlatform(BodyId id)
	{
		using (syncMonitor.Enter())
			return storage.IsValid(id) && storage.extras[(int)id.index].snapToPlatform;
	}

	// The kinematic body a snapped body was riding at the end of the last step.
	public bool TryGetPlatform(BodyId id, out BodyId platform)
	{
		using (syncMonitor.Enter())
		{
			platform = storage.IsValid(id) ? storage.extras[(int)id.index].platform : default;
			return storage.IsValid(platform);
		}
	}

	private Vector2D PlatformPointVelocity(int platform, int rider)
	{
		return storage.velocities[platform] + Vector2D.Cross(storage.angularVelocities[platform], storage.Com(rider) - storage.Com(platform));
	}

	private bool IsSnapRider(int index) => storage.active[index] && storage.extras[index].snapToPlatform
		&& storage.motions[index] == .Dynamic && !storage.flags[index].HasFlag(.IsStatic);

	// Serial, after velocity integration (kinematic velocities are final there).
	private void ApplyPlatformSnap()
	{
		for (int i in storage.MovingSlots)
		{
			var extra = ref storage.extras[i];
			int platform = -1;
			if (!IsSnapRider(i) || !storage.TryGetIndex(extra.platform, out platform) || storage.motions[platform] != .Kinematic)
				continue;
			Vector2D change = PlatformPointVelocity(platform, i) - extra.platformVelocity;
			if (storage.flags[i].HasFlag(.IsSleeping))
			{
				if (change == .Zero)
					continue;
				storage.WakeBody(i);
			}
			storage.velocities[i] += change;
		}
	}

	// Serial, after impulses are published. Sleeping riders keep what they had.
	private void RecordPlatforms()
	{
		bool any = false;
		for (int i in storage.MovingSlots)
		{
			if (!IsSnapRider(i) || storage.flags[i].HasFlag(.IsSleeping))
				continue;
			storage.extras[i].platform = default;
			storage.extras[i].platformVelocity = .Zero;
			any = true;
		}
		if (!any || worldGravity.LengthSquared <= 0.0f)
			return;

		// One pass per level of a stack; manifold order is deterministic.
		Vector2D up = -worldGravity.Normalized;
		bool changed = true;
		while (changed)
		{
			changed = false;
			for (let manifold in ref stepManifolds)
			{
				float load = 0.0f;
				for (int point < manifold.pointCount)
					load += manifold.points[point].normalImpulse;
				int a = -1;
				int b = -1;
				if (manifold.isSensor || load <= 0.0f || !storage.TryGetIndex(manifold.bodyA, out a) || !storage.TryGetIndex(manifold.bodyB, out b))
					continue;
				float lean = Vector2D.Dot(manifold.normal, up);
				if (Math.Abs(lean) < SnapSupportCos)
					continue;
				int rider = lean > 0.0f ? a : b;
				int support = lean > 0.0f ? b : a;
				if (!IsSnapRider(rider) || storage.flags[rider].HasFlag(.IsSleeping) || storage.extras[rider].platform.IsValid)
					continue;

				int platform = support;
				if (storage.motions[support] != .Kinematic
					&& (!IsSnapRider(support) || !storage.TryGetIndex(storage.extras[support].platform, out platform)))
					continue;
				storage.extras[rider].platform = storage.GetId(platform);
				storage.extras[rider].platformVelocity = PlatformPointVelocity(platform, rider);
				changed = true;
			}
		}
	}
}
