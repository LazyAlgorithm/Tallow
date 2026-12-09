using System;

namespace Tallow;

/// Identity and factory for explicitly constructed Stampede2D worlds.
class Stampede2DPhysicsBackend : PhysicsBackend2D
{
	public override StringView Id => "Stampede2D";
	public override StringView DisplayName => "Stampede2D";
	public override int32 IntegrationVersion => 1;
	public override StringView LibraryVersion => "Stampede2D 0.10.0 (f1756aa+src.9573a125341c, serial)";
	public override bool Available => true;

	public override PhysicsWorld2D CreateWorld2D() => NewWorld(this);

	/// Null (and logged) when the world cannot be configured.
	public static Stampede2DPhysicsWorld NewWorld(PhysicsBackend2D provider)
	{
		let world = new Stampede2DPhysicsWorld(provider);
		if (!world.Configure())
		{
			Log.Error("Stampede2D world creation failed (solver settings); no 2D simulation.");
			delete world;
			return null;
		}
		return world;
	}
}
