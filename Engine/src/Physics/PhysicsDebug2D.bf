using System;

namespace Tallow;

/// What the planar physics debug view draws, as the provider's debug-render bits.
enum PhysicsDebugCategory2D : uint32
{
	None = 0,
	Colliders = 1,
	BodyAxes = 2,
	Joints = 8,
	Contacts = 16,
	All = Colliders | BodyAxes | Joints | Contacts
}

/// D5f: draws the 2D provider's own debug lines for the live bodies, colliders,
/// joints and contacts of a playing scene. Off by default. `InScene` draws them as
/// editor gizmos (Scene view only); `InGame` draws them as DebugDraw lines, which
/// every view shows (the Game view, the Scene view and a player run with
/// `--physics2d-debug`). Lines lie on the z = 0 plane in world metres. An edit-mode
/// scene has no planar world and draws nothing; use the authoring gizmos there.
static class PhysicsDebug2D
{
	public static bool InScene;
	public static bool InGame;
	public static PhysicsDebugCategory2D Categories = .All;

	/// One colour per category, so overlapping debug geometry stays readable.
	public static Color ColorOf(PhysicsDebugCategory2D category)
	{
		switch (category)
		{
		case .Colliders: return .(0.3f, 0.9f, 1, 1);
		case .BodyAxes: return .(1, 0.35f, 0.35f, 1);
		case .Joints: return .(0.75f, 0.5f, 1, 1);
		case .Contacts: return .(1, 1, 0.2f, 1);
		default: return .(1, 1, 1, 1);
		}
	}

	/// Appends the provider's lines for `categories` to `target`, coloured per
	/// category. Returns the number of lines added; 0 without a live planar world,
	/// with no categories, or if the provider refuses the request.
	public static int Emit(Scene scene, LineBatch target, PhysicsDebugCategory2D categories)
	{
		let world = scene?.Physics2D;
		if (world == null || target == null)
			return 0;
		int added = 0;
		PhysicsDebugCategory2D[4] order = .(.Colliders, .BodyAxes, .Joints, .Contacts);
		for (let category in order)
		{
			if (!categories.HasFlag(category))
				continue;
			var count = world.DebugLines((uint32)category, .());
			if (count <= 0)
				continue;
			let lines = new PhysicsDebugLine2D[count];
			defer delete lines;
			count = Math.Min(count, world.DebugLines((uint32)category, lines));
			let color = ColorOf(category);
			for (int i < count)
			{
				let line = lines[i];
				if (!line.a.x.IsFinite || !line.a.y.IsFinite || !line.b.x.IsFinite || !line.b.y.IsFinite)
					continue;
				target.Line(.(line.a.x, line.a.y, 0), .(line.b.x, line.b.y, 0), color);
				added++;
			}
		}
		return added;
	}

	/// The per-frame hook (editor and player): emits into the batch the switches choose.
	public static int Frame(Scene scene)
	{
		if (InGame)
			return Emit(scene, DebugDraw.Lines, Categories);
		if (InScene)
			return Emit(scene, Gizmos.Lines, Categories);
		return 0;
	}
}
