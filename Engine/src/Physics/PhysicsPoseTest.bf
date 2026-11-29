using System;

namespace Tallow;

/// Numerical and Transform-adapter gate, not the mixed solver ownership gate.
static class PhysicsPoseTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D3b pose math: {what}"); }
	}
	static bool Near(Vector3 a, Vector3 b) => (a-b).Length < 1.0e-5f;
	static bool SameRotation(Quaternion a, Quaternion b) =>
		(a * Vector3.Right - b * Vector3.Right).Length < 1.0e-5f &&
		(a * Vector3.Up - b * Vector3.Up).Length < 1.0e-5f;

	static void Resolution()
	{
		// All eligibility/readiness combinations, including a failed owner and
		// an operational alternate provider: failure must never reassign writes.
		for (int bits < 16)
		{
			let e2 = (bits & 1) != 0, e3 = (bits & 2) != 0;
			let r2 = (bits & 4) != 0, r3 = (bits & 8) != 0;
			for (int p < 4)
			{
				let policy = (PhysicsPosePolicy)p;
				PhysicsPoseSource expected = .Transform;
				if (policy == .Auto) expected = e3 ? .Physics3D : e2 ? .Physics2D : .Transform;
				else if (policy == .Physics2D) expected = .Physics2D;
				else if (policy == .Physics3D) expected = .Physics3D;
				let available = expected == .Transform || (expected == .Physics2D ? e2 && r2 : e3 && r3);
				let error = PhysicsPoseMath.Resolve(policy,e2,e3,r2,r3,var source);
				Check(source == expected && error == (available ? .None : .OwnerUnavailable), "owner and availability truth table");
				Check(PhysicsPoseMath.Follows(source,true) == (expected != .Physics2D) &&
					PhysicsPoseMath.Follows(source,false) == (expected != .Physics3D), "entire nonowner body follows");
			}
		}
		Check(PhysicsPoseMath.Resolve((PhysicsPosePolicy)100,true,true,true,true,var invalid) == .InvalidPolicy,
			"invalid policy is an error");
	}

	static void Decomposition()
	{
		Check(Near(PhysicsPoseMath.PlanarRotation(Math.PI_f/2) * Vector3.Right, Vector3.Up), "+X to +Y convention");
		PhysicsPose input = .() { position = .(2,3,7), rotation = .Identity, localScale = .(2,-3,4) };
		for (int i < 2048)
		{
			// Deterministic tilted rotations, both quaternion signs, many turns.
			let q = Quaternion.Euler(i * 13.7f, i * 3.1f, i * 9.3f);
			input.rotation = (i % 2 == 0) ? q : Quaternion(-q.x,-q.y,-q.z,-q.w);
			Check(PhysicsPoseMath.Capture(input,false,0,var snapshot) == .None, "capture arbitrary normalized rotation");
			Check(SameRotation(snapshot.residual * PhysicsPoseMath.PlanarRotation(snapshot.angle),q), "decomposition round trip");
			let replacement = snapshot.angle + 0.7f;
			Check(PhysicsPoseMath.Merge(snapshot,.Physics2D,.() { position = .(10,11), angle = replacement },default,var merged) == .None,
				"planar candidate accepted");
			Check(merged.position == Vector3(10,11,7) && merged.localScale == input.localScale,
				"planar candidate owns XY and preserves Z and signed local scale");
			Check(SameRotation(merged.rotation * PhysicsPoseMath.PlanarRotation(replacement).Conjugate,snapshot.residual),
				"planar readback preserves residual tilt");
			var opposite = input; opposite.rotation = .(-input.rotation.x,-input.rotation.y,-input.rotation.z,-input.rotation.w);
			Check(PhysicsPoseMath.Capture(opposite,true,snapshot.angle,var signedSnapshot) == .None &&
				Math.Abs(signedSnapshot.angle-snapshot.angle) < 1.0e-5f, "quaternion sign has no twist jump");
		}
		float prior = 0;
		for (int i = 0; i <= 2880; i++)
		{
			let expected = i * Mathf.Deg2Rad;
			input.rotation = PhysicsPoseMath.PlanarRotation(expected);
			Check(PhysicsPoseMath.Capture(input,i != 0,prior,var snapshot) == .None && Math.Abs(snapshot.angle-expected) < 1.0e-5f,
				"eight positive turns unwrap across branch cuts");
			prior = snapshot.angle;
		}
		for (int i = 2880; i >= -2880; i--)
		{
			let expected = i * Mathf.Deg2Rad;
			input.rotation = PhysicsPoseMath.PlanarRotation(expected);
			Check(PhysicsPoseMath.Capture(input,true,prior,var snapshot) == .None && Math.Abs(snapshot.angle-expected) < 1.0e-5f,
				"reverse turns unwrap across zero and negative branch cuts");
			prior = snapshot.angle;
		}
		// Exact and near-singular twists use history, not an arbitrary Euler axis.
		input.rotation = .(1,0,0,0);
		Check(PhysicsPoseMath.Capture(input,false,float.NaN,var first) == .None && first.angle == 0,
			"first singular capture uses zero and ignores absent history");
		input.rotation = .(1,0,1.0e-8f,1.0e-8f);
		Check(PhysicsPoseMath.Capture(input,true,12.3f,var singular) == .None && singular.angle == 12.3f &&
			SameRotation(singular.residual * PhysicsPoseMath.PlanarRotation(singular.angle),input.rotation.Normalized),
			"near-singular twist retains prior angle and reconstructs full rotation");
		input.rotation = .(1.0e30f,-2.0e30f,3.0e30f,4.0e30f);
		Check(PhysicsPoseMath.Capture(input,false,0,var large) == .None && Math.Abs(Quaternion.Dot(large.input.rotation,large.input.rotation)-1) < 1.0e-6f,
			"finite quaternion normalization avoids overflow");
	}

	static PhysicsPose Read(Transform transform) => .() {
		position = transform.Position, rotation = transform.Rotation, localScale = transform.LocalScale };

	static void Hierarchy()
	{
		let scene = scope Scene();
		let parent = scene.CreateGameObject("pose parent").Transform;
		let child = scene.CreateGameObject("pose child").Transform;
		parent.SetPositionAndRotation(.(1,2,3),Quaternion.Euler(20,30,40)); parent.LocalScale = .(2,2,2);
		child.SetPositionAndRotation(.(4,5,7),Quaternion.Euler(25,35,45)); child.LocalScale = .(1,2,3);
		let before = Read(child);
		child.SetParent(parent,true);
		Check(Near(child.Position,before.position) && SameRotation(child.Rotation,before.rotation), "existing preserve-world parenting");
		float prior = 0;
		for (int tick < 100)
		{
			// External edits happen before capture, as required by D2. This
			// adapter deliberately does not pretend to test a solver coordinator.
			if (tick == 20) child.SetPositionAndRotation(.(8,9,11),Quaternion.Euler(10,20,30));
			if (tick == 40) parent.Position = .(3,4,6);
			if (tick == 60) child.SetParent(null,true);
			if (tick == 80) child.SetParent(parent,false);
			let input = Read(child);
			Check(PhysicsPoseMath.CaptureTransform(child,tick != 0,prior,var snapshot) == .None, "capture current hierarchy world pose");
			PhysicsPose2D candidate = .() { position = .(input.position.x+0.01f,input.position.y-0.02f), angle = snapshot.angle+0.03f };
			Check(PhysicsPoseMath.Merge(snapshot,.Physics2D,candidate,default,var merged) == .None, "merge parented planar pose");
			let version = child.Version;
			Check(PhysicsPoseMath.CommitTransform(child,merged) == .None && child.Version == version+2,
				"one shared world-pose setter per adapter commit");
			Check(Near(child.Position,merged.position) && SameRotation(child.Rotation,merged.rotation) && child.LocalScale == input.localScale,
				"world-space result converts through existing parent inverse without extra delta");
			Check(Math.Abs(child.Position.z-input.position.z) < 1.0e-5f, "teleport and parent edits preserve recaptured Z");
			prior = candidate.angle;
		}
	}

	static void ParentValidation()
	{
		let before = sFailed;
		let scene = scope Scene();
		let ancestor = scene.CreateGameObject("guard ancestor").Transform;
		let parent = scene.CreateGameObject("guard parent").Transform;
		let child = scene.CreateGameObject("guard child").Transform;
		parent.SetParent(ancestor,false); child.SetParent(parent,false);
		child.LocalPosition = .(1,2,3); child.LocalRotation = Quaternion.Euler(10,20,30);
		child.LocalScale = .(2,-3,4);
		PhysicsPose target = .() { position = .(4,5,7), rotation = Quaternion.Euler(25,35,45), localScale = .(99,99,99) };
		// A singular direct parent or ancestor, a numerically unrepresentable
		// inverse and nonfinite frames all fail before either local channel writes.
		for (int scenario < 9)
		{
			ancestor.LocalScale = .One; parent.LocalScale = .One;
			ancestor.LocalPosition = .Zero;
			ancestor.LocalRotation = .Identity; parent.LocalRotation = .Identity;
			switch (scenario)
			{
			case 0: parent.LocalScale = .(0,1,1);
			case 1: parent.LocalScale = .(1,0,1);
			case 2: parent.LocalScale = .(1,1,0);
			case 3: ancestor.LocalScale = .(0,1,1);
			case 4: ancestor.LocalScale = .(1.0e-8f,1.0e-8f,1.0e-8f);
			case 5: ancestor.LocalScale = .(float.PositiveInfinity,1,1);
			case 6: ancestor.LocalPosition = .(float.NaN,0,0);
			case 7: ancestor.LocalRotation = default;
			case 8: parent.LocalRotation = default;
			}
			let position = child.LocalPosition, rotation = child.LocalRotation;
			let scale = child.LocalScale, version = child.Version;
			Check(PhysicsPoseMath.CaptureTransform(child,false,0,var snapshot) == .InvalidParent,
				"invalid parent capture has typed error");
			Check(PhysicsPoseMath.CommitTransform(child,target) == .InvalidParent && child.Version == version &&
				child.LocalPosition == position && child.LocalRotation == rotation && child.LocalScale == scale,
				"invalid parent commit preserves both local channels, scale and version");
		}
		ancestor.LocalPosition = .Zero; ancestor.LocalScale = .One; parent.LocalRotation = .Identity;
		// Matrix4 supports reflected and sheared invertible hierarchies. Shape
		// eligibility is a separate check; the shared pose adapter must not flatten them.
		ancestor.SetPositionAndRotation(.(1,2,3),Quaternion.Euler(20,30,40)); ancestor.LocalScale = .(-2,3,4);
		parent.LocalRotation = Quaternion.Euler(15,25,35); parent.LocalScale = .(1,2,1);
		Check(PhysicsPoseMath.CaptureTransform(child,false,0,var recovered) == .None &&
			PhysicsPoseMath.CommitTransform(child,target) == .None && Near(child.Position,target.position) &&
			SameRotation(child.Rotation,target.rotation) && child.LocalScale == Vector3(2,-3,4),
			"restoring an invertible reflected/sheared hierarchy recovers without scale writes");
		// An invertible frame can still overflow when converting this particular
		// world position. Refuse the entire publication before writing position.
		ancestor.SetPositionAndRotation(.Zero,.Identity); ancestor.LocalScale = .One;
		parent.LocalRotation = .Identity; parent.LocalScale = .(0.1f,1,1);
		target.position = .(float.MaxValue,0,0);
		let version = child.Version, localPosition = child.LocalPosition, localRotation = child.LocalRotation;
		Check(PhysicsPoseMath.CommitTransform(child,target) == .InvalidParent && child.Version == version &&
			child.LocalPosition == localPosition && child.LocalRotation == localRotation,
			"local conversion overflow fails before any write");
		parent.LocalScale = .One; target.position = .(4,5,7); target.rotation = default;
		let afterParentEdit = child.Version;
		Check(PhysicsPoseMath.CommitTransform(child,target) == .InvalidPose && child.Version == afterParentEdit,
			"invalid solver rotation does not partially publish position");
		Check(PhysicsPoseMath.CaptureTransform(null,false,0,var absent) == .InvalidPose &&
			PhysicsPoseMath.CommitTransform(null,target) == .InvalidPose, "null Transform refused");
		child.SetParent(null,true); target.rotation = .(0,0,0,2);
		let unparentedScale = child.LocalScale;
		Check(PhysicsPoseMath.CommitTransform(child,target) == .None && Near(child.Position,target.position) &&
			child.Rotation == Quaternion.Identity && child.LocalScale == unparentedScale,
			"unparented publication normalizes candidate and preserves scale");
		Console.WriteLine(sFailed == before ? "D3b pose-parent RESULT PASS (coordinator not installed)" : "D3b pose-parent RESULT FAIL");
	}

	static void ChannelsAndErrors()
	{
		PhysicsPose input = .() { position = .(1,2,7), rotation = Quaternion.Euler(30,40,50), localScale = .(2,3,4) };
		Check(PhysicsPoseMath.Capture(input,false,0,var snapshot) == .None, "channel input");
		PhysicsPose spatial = .() { position = .(8,9,10), rotation = Quaternion.Euler(60,70,80), localScale = .(99,99,99) };
		PhysicsPose2D invalidPlanar = .() { position = .(float.NaN,0), angle = float.NaN };
		Check(PhysicsPoseMath.Merge(snapshot,.Physics3D,invalidPlanar,spatial,var merged3D) == .None &&
			merged3D.position == spatial.position && SameRotation(merged3D.rotation,spatial.rotation) && merged3D.localScale == input.localScale,
			"3D owns entire world pose, never scale; invalid follower data ignored");
		Check(PhysicsPoseMath.Merge(snapshot,.Transform,invalidPlanar,default,var authored) == .None &&
			authored.position == input.position && SameRotation(authored.rotation,input.rotation) && authored.localScale == input.localScale,
			"Transform source ignores both solver candidates");
		Check(PhysicsPoseMath.Merge(snapshot,.Physics2D,invalidPlanar,spatial,var bad) == .InvalidPose, "invalid authoritative XY rejected");
		invalidPlanar.position = .Zero;
		Check(PhysicsPoseMath.Merge(snapshot,.Physics2D,invalidPlanar,spatial,out bad) == .InvalidAngle, "invalid authoritative angle rejected");
		spatial.rotation = default;
		Check(PhysicsPoseMath.Merge(snapshot,.Physics3D,default,spatial,out bad) == .InvalidPose, "zero authoritative rotation rejected");
		Check(PhysicsPoseMath.Merge(snapshot,(PhysicsPoseSource)100,default,spatial,out bad) == .InvalidPolicy, "invalid source rejected");
		Check(PhysicsPoseMath.Capture(input,true,float.PositiveInfinity,var invalid) == .InvalidAngle, "invalid prior angle rejected");
		input.rotation = default;
		Check(PhysicsPoseMath.Capture(input,false,0,out invalid) == .InvalidPose, "zero capture rotation rejected");
		input.rotation = .(0,0,0,float.PositiveInfinity);
		Check(PhysicsPoseMath.Capture(input,false,0,out invalid) == .InvalidPose, "infinite capture rotation rejected");
		input.rotation = .Identity; input.position.z = float.NaN;
		Check(PhysicsPoseMath.Capture(input,false,0,out invalid) == .InvalidPose, "nonfinite off-plane position rejected");
		input.position = .Zero; input.localScale.y = float.PositiveInfinity;
		Check(PhysicsPoseMath.Capture(input,false,0,out invalid) == .InvalidPose, "nonfinite scale rejected");
	}

	static void ProviderReadback(PhysicsBackend2D provider)
	{
		let world = provider.CreateWorld2D();
		if (world == null) { Check(false,"readback provider"); return; }
		defer delete world;
		Check(world.SetGravity(.Zero), "readback gravity");
		PhysicsBodyDesc2D desc = .(); desc.motion = .Dynamic; desc.halfExtents = .(2,0.1f);
		desc.pose = .() { position = .(4,5), angle = Math.PI_f/2 };
		PhysicsBodySettings2D settings = .(); settings.angularDamping = 0; settings.linearDamping = 0;
		let body = world.CreateConfiguredBody(desc,.Zero,settings);
		Check(body != 0 && world.PrepareQueries(), "readback configured planar body");
		// The native elongated box's local X really points along world +Y.
		Check(world.RaycastHit(.(4,8),.(0,-1),10,uint32.MaxValue,0,false,var hit) &&
			hit.body == body && Math.Abs(hit.distance-1) < 1.0e-4f, "provider quarter-turn shape agrees with quaternion convention");
		Check(world.SetVelocity(body,.() { linear = .(1,2), angular = 0.6f }), "readback planar velocity");
		PhysicsPose input = .() { position = .(4,5,7), rotation = Quaternion.Euler(20,30,90), localScale = .(2,3,4) };
		Check(PhysicsPoseMath.Capture(input,false,0,var snapshot) == .None,"readback tilted input");
		for (int tick < 120)
		{
			PhysicsPose2D pose = default;
			Check(world.Step(1.0f/60) && world.GetPose(body,out pose), "real solver readback");
			Check(PhysicsPoseMath.Merge(snapshot,.Physics2D,pose,default,var merged) == .None &&
				merged.position.x == pose.position.x && merged.position.y == pose.position.y &&
				merged.position.z == 7 && merged.localScale == input.localScale &&
				SameRotation(merged.rotation * PhysicsPoseMath.PlanarRotation(pose.angle).Conjugate,snapshot.residual),
				"real provider trajectory merges without losing off-plane channels");
		}
	}

	public static int Run(PhysicsBackend2D provider)
	{
		sFailed = 0;
		Resolution(); Decomposition(); Hierarchy(); ParentValidation(); ChannelsAndErrors();
		ProviderReadback(provider);
		Console.WriteLine(sFailed == 0 ? "D3b pose-math RESULT PASS (coordinator not installed)" : "D3b pose-math RESULT FAIL");
		return sFailed == 0 ? 0 : 1;
	}
}
