using System;

namespace Tallow;

/// Primitive preparation and provider gate; does not claim authored-body or
/// mixed-owner coordination coverage.
static class PhysicsColliderTransform2DTest
{
	static int sFailed;
	static void Check(bool ok, StringView message)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D3b collider transform: {message}"); }
	}
	static bool Near(Vector2 a, Vector2 b) => (a-b).Length < 1.0e-4f;

	static void Shapes(PhysicsBackend2D provider)
	{
		let scene = scope Scene();
		let transform = scene.CreateGameObject("planar geometry").Transform;
		let world = provider.CreateWorld2D();
		defer delete world;
		if (world == null) { Check(false,"provider world"); return; }
		Check(world.SetGravity(.Zero),"zero gravity");
		for (int shape < 3) for (int reflection < 4)
		{
			let sx = (reflection & 1) == 0 ? 2.0f : -2.0f;
			let sy = (reflection & 2) == 0 ? 2.0f : -2.0f;
			transform.SetPositionAndRotation(.(4,5,37),PhysicsPoseMath.PlanarRotation(Math.PI_f/2));
			transform.LocalScale = .(sx,sy,-3);
			PhysicsColliderGeometry2D local = .(); local.shape = (.)shape;
			local.halfExtents = .(1,0.5f); local.radius = 0.25f; local.center = .(1,-0.5f);
			let position = transform.LocalPosition, rotation = transform.LocalRotation;
			let scale = transform.LocalScale, version = transform.Version;
			PhysicsBodyDesc2D body = default; Vector2 center = .Zero;
			Check(PhysicsColliderTransform2D.Prepare(transform,local,out body,out center) == .None &&
				Near(center,.(sx,-0.5f*sy)) && Near(body.pose.position,.(4,5)) &&
				Math.Abs(body.pose.angle-Math.PI_f/2) < 1.0e-5f && body.motion == .Static && body.sensor == 0,
				"shape scaled at quarter turn with signed offset and no body policy");
			Check(transform.LocalPosition == position && transform.LocalRotation == rotation &&
				transform.LocalScale == scale && transform.Version == version,
				"preparation preserves all shared Transform channels and version");
			let id = world.CreateConfiguredBody(body,center,.());
			let worldCenter = transform.TransformPoint(.(local.center.x,local.center.y,0));
			let extent = shape == 0 ? 2.0f : shape == 1 ? 0.5f : 0.5f;
			PhysicsQueryHit2D hit = default;
			Check(id != 0 && world.RaycastHit(.(worldCenter.x,worldCenter.y+5),.(0,-1),10,
				uint32.MaxValue,0,false,out hit) && hit.body == id && Math.Abs(hit.distance-(5-extent)) < 1.0e-4f,
				"live ray hits scaled primitive at transformed reflected offset");
			PhysicsBodyDesc2D probe = .(); probe.shape = .Circle; probe.radius = 0.1f;
			probe.pose.position = .(worldCenter.x,worldCenter.y);
			PhysicsQueryHit2D[4] hits = default;
			Check(world.QueryShape(probe,.Zero,0,uint32.MaxValue,0,false,hits) == 1 && hits[0].body == id,
				"live overlap observes prepared geometry independent of visual Z");
			probe.pose.position.x -= 5;
			Check(world.QueryShape(probe,.(1,0),10,uint32.MaxValue,0,false,hits) == 1 && hits[0].body == id,
				"live cast observes prepared geometry");
			PhysicsDebugLine2D[256] lines = default;
			Check(world.DebugLines(1,lines) > 0 && world.DestroyBody(id),"debug geometry and teardown");
		}
		// Nonuniform box dimensions stay exact; no circle-to-ellipse approximation.
		transform.LocalRotation = .Identity; transform.LocalScale = .(-2,3,4);
		PhysicsColliderGeometry2D geometry = .(); geometry.center = .(1,2); geometry.halfExtents = .(2,4);
		Check(PhysicsColliderTransform2D.Prepare(transform,geometry,var prepared,var offset) == .None &&
			prepared.halfExtents == Vector2(4,12) && offset == Vector2(-2,6),"nonuniform reflected box");
		for (int shape = 1; shape < 3; shape++)
		{
			geometry.shape = (.)shape;
			Check(PhysicsColliderTransform2D.Prepare(transform,geometry,out prepared,out offset) == .UnsupportedScale &&
				prepared.pose == default && offset == Vector2.Zero,"nonuniform curved primitive fails without output");
		}
		geometry.shape = .Capsule; geometry.halfExtents.y = 0; transform.LocalScale = .(2,2,1);
		Check(PhysicsColliderTransform2D.Prepare(transform,geometry,out prepared,out offset) == .None &&
			prepared.halfExtents.y == 0 && prepared.radius == 1,"zero straight-section capsule remains valid");
	}

	static void HierarchyAndErrors()
	{
		let scene = scope Scene();
		let parent = scene.CreateGameObject("collider parent").Transform;
		let child = scene.CreateGameObject("collider child").Transform;
		child.SetParent(parent,false);
		PhysicsColliderGeometry2D local = .(); local.center = .(1,2);
		PhysicsBodyDesc2D body = default; Vector2 center = .Zero;
		parent.SetPositionAndRotation(.(3,4,9),PhysicsPoseMath.PlanarRotation(0.3f)); parent.LocalScale = .(2,2,3);
		child.LocalPosition = .(1,2,7); child.LocalRotation = PhysicsPoseMath.PlanarRotation(0.7f); child.LocalScale = .(-3,4,2);
		Check(PhysicsColliderTransform2D.Prepare(child,local,out body,out center) == .None &&
			Near(body.halfExtents,.(3,4)) && Near(center,.(-6,16)) && Math.Abs(body.pose.angle-1) < 1.0e-5f,
			"nested planar hierarchy composes scale/rotation without flattening Transform");
		let expected = child.TransformPoint(.(1,2,0));
		let actual = PhysicsPoseMath.PlanarRotation(body.pose.angle)*Vector3(center.x,center.y,0);
		Check(Near(.(actual.x+body.pose.position.x,actual.y+body.pose.position.y),.(expected.x,expected.y)),
			"nested signed offset matches full Transform point");
		// Teleports, parent movement and keep-world reparenting are recaptured.
		child.Position = .(11,12,39); parent.Position = .(8,9,11);
		let moved = child.Position;
		Check(PhysicsColliderTransform2D.Prepare(child,local,out body,out center) == .None &&
			Near(body.pose.position,.(moved.x,moved.y)),"teleport and parent movement recaptured");
		child.SetParent(null,true);
		Check(PhysicsColliderTransform2D.Prepare(child,local,out body,out center) == .None &&
			Near(body.pose.position,.(moved.x,moved.y)) && child.Position.z == moved.z,
			"keep-world unparent preserves planar geometry and off-plane pose");
		child.SetParent(parent,false); child.LocalPosition = .(1,2,3); child.LocalRotation = .Identity; child.LocalScale = .One;
		for (int scenario < 10)
		{
			parent.LocalScale = .One; parent.LocalRotation = .Identity;
			child.LocalScale = .One; child.LocalRotation = .Identity;
			PhysicsColliderTransformError2D error = .UnsupportedFrame;
			switch (scenario)
			{
			case 0: child.LocalRotation = Quaternion.Euler(20,0,0);
			case 1: parent.LocalRotation = Quaternion.Euler(0,25,0);
			case 2: parent.LocalScale = .(2,3,1); child.LocalRotation = PhysicsPoseMath.PlanarRotation(0.5f);
			case 3: child.LocalScale = .(0,1,1); error = .InvalidTransform;
			case 4: child.LocalScale = .(1,1,0); error = .InvalidTransform;
			case 5: parent.LocalScale = .(1,0,1); error = .InvalidParent;
			case 6: child.LocalRotation = default; error = .InvalidTransform;
			case 7: child.LocalRotation = .(0,0,float.NaN,1); error = .InvalidTransform;
			case 8: child.LocalScale = .(float.PositiveInfinity,1,1); error = .InvalidTransform;
			case 9: parent.LocalScale = .(-2,2,1); child.LocalRotation = PhysicsPoseMath.PlanarRotation(0.5f);
			}
			let position = child.LocalPosition, rotation = child.LocalRotation, scale = child.LocalScale;
			let version = child.Version;
			let failure = PhysicsColliderTransform2D.Prepare(child,local,out body,out center);
			Check(failure == error &&
				body.pose == default && center == Vector2.Zero && child.LocalPosition == position &&
				// NaN is not equal to itself; check that it remains NaN.
				(scenario == 7 ? child.LocalRotation.z.IsNaN : child.LocalRotation == rotation) &&
				child.LocalScale == scale && child.Version == version,
				scope $"invalid hierarchy case {scenario} (got {failure}, expected {error}) refuses geometry atomically");
		}
		parent.LocalScale = .One; parent.LocalRotation = .Identity;
		child.LocalRotation = .Identity; child.LocalScale = .One;
		Check(PhysicsColliderTransform2D.Prepare(child,local,out body,out center) == .None,"restored frame recovers");
		Check(PhysicsColliderTransform2D.Prepare(null,local,out body,out center) == .InvalidTransform,"null Transform refused");
		for (int scenario < 10)
		{
			local = .(); child.LocalScale = .One; child.LocalPosition = .Zero;
			switch (scenario)
			{
			case 0: local.shape = (.)99;
			case 1: local.center.x = float.NaN;
			case 2: local.halfExtents.x = 0;
			case 3: local.halfExtents.y = -1;
			case 4: local.shape = .Circle; local.radius = float.PositiveInfinity;
			case 5: local.shape = .Capsule; local.halfExtents.y = -1;
			case 6: local.halfExtents.x = float.MaxValue; child.LocalScale = .(2,1,1);
			case 7: local.center.x = float.MaxValue; child.LocalScale = .(2,1,1);
			case 8: local.halfExtents.x = 1.0e-30f; child.LocalScale = .(1.0e-30f,1,1);
			case 9: local.center.x = float.MaxValue; child.LocalPosition = .(float.MaxValue,0,0);
			}
			Check(PhysicsColliderTransform2D.Prepare(child,local,out body,out center) == .InvalidGeometry &&
				body.pose == default && center == Vector2.Zero,"invalid/overflowing/underflowing geometry refused");
		}
	}

	static void ReflectedAncestors(PhysicsBackend2D provider)
	{
		let scene = scope Scene();
		let parent = scene.CreateGameObject("reflected ancestor").Transform;
		let child = scene.CreateGameObject("rotated collider").Transform;
		child.SetParent(parent,false);
		for (int shape < 3) for (int reflection < 4) for (int movement < 3)
		{
			parent.LocalScale = .((reflection & 1) == 0 ? 2 : -2,(reflection & 2) == 0 ? 2 : -2,-3);
			parent.SetPositionAndRotation(.(3+movement,4-movement,10+movement),PhysicsPoseMath.PlanarRotation(0.2f+0.3f*movement));
			child.LocalPosition = .(1,2,7); child.LocalRotation = PhysicsPoseMath.PlanarRotation(0.5f);
			child.LocalScale = .(-1,1,2);
			PhysicsColliderGeometry2D geometry = .(); geometry.shape = (.)shape;
			geometry.halfExtents = .(1,0.5f); geometry.radius = 0.25f; geometry.center = .(0.7f,-0.3f);
			let position = child.LocalPosition, rotation = child.LocalRotation, scale = child.LocalScale, version = child.Version;
			PhysicsBodyDesc2D body = default; Vector2 center = .Zero; float angle = 0;
			Check(PhysicsColliderTransform2D.Prepare(child,geometry,out body,out center,out angle) == .None,
				"full basis preparation accepts reflected/rotated ancestors");
			let world = provider.CreateWorld2D();
			if (world == null) { Check(false,"reflected world creation"); return; }
			defer delete world;
			let id = world.CreateConfiguredBody(body,center,.(),angle);
			let expected = child.TransformPoint(.(geometry.center.x,geometry.center.y,0));
			let up = child.LocalToWorld.Up.Normalized;
			let extent = shape == 0 ? 1.0f : shape == 1 ? 0.5f : 1.5f;
			PhysicsQueryHit2D hit = default;
			Check(id != 0 && world.RaycastHit(.(expected.x+up.x*5,expected.y+up.y*5),.(-up.x,-up.y),10,
				uint32.MaxValue,0,false,out hit) && hit.body == id && Math.Abs(hit.distance-(5-extent)) < 1.0e-4f,
				"reflected world-matrix boundary matches live shape along local Y");
			let right = child.LocalToWorld.Right.Normalized;
			let width = shape == 0 ? 2.0f : 0.5f;
			Check(world.RaycastHit(.(expected.x+right.x*5,expected.y+right.y*5),.(-right.x,-right.y),10,
				uint32.MaxValue,0,false,out hit) && Math.Abs(hit.distance-(5-width)) < 1.0e-4f,
				"reflected world-matrix boundary matches live shape along local X");
			Check(world.GetPose(id,var actual) && Near(actual.position,body.pose.position) && actual.angle == body.pose.angle,
				"collider-local orientation does not rewrite shared body frame");
			Check(child.LocalPosition == position && child.LocalRotation == rotation && child.LocalScale == scale && child.Version == version,
				"reflected preparation and provider creation preserve shared channels");
			Check(world.DestroyBody(id),"reflected collider teardown");
		}
		// Both overloads reject actual shear/tilt; extended output is atomic.
		PhysicsColliderGeometry2D geometry = .();
		PhysicsBodyDesc2D body = default; Vector2 center = .Zero; float angle = 3;
		parent.LocalScale = .(2,3,1); parent.LocalRotation = .Identity;
		Check(PhysicsColliderTransform2D.Prepare(child,geometry,out body,out center,out angle) == .UnsupportedFrame &&
			body.pose == default && center == Vector2.Zero && angle == 0,"full basis refuses shear with empty outputs");
		parent.LocalScale = .One; parent.LocalRotation = Quaternion.Euler(20,0,0);
		Check(PhysicsColliderTransform2D.Prepare(child,geometry,out body,out center,out angle) == .UnsupportedFrame && angle == 0,
			"full basis refuses tilt");
	}

	public static int Run(PhysicsBackend2D provider)
	{
		sFailed = 0;
		Shapes(provider); HierarchyAndErrors(); ReflectedAncestors(provider);
		Console.WriteLine(sFailed == 0 ? "D3b collider-transform RESULT PASS (authoring/coordinator not installed)" : "D3b collider-transform RESULT FAIL");
		return sFailed == 0 ? 0 : 1;
	}
}
