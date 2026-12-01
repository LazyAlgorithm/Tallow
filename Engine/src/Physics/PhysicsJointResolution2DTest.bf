using System;
using System.IO;

namespace Tallow;

static class PhysicsJointResolution2DTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D3b joint-resolution: {what}"); }
	}

	static GameObject Actor(Scene scene, StringView name)
	{
		let obj = scene.CreateGameObject(name);
		obj.AddComponent<Rigidbody2D>(); obj.AddComponent<Collider2D>();
		return obj;
	}

	static PhysicsBodyReference2D Body(Scene scene, GameObject obj, PhysicsMotion motion = .Dynamic)
	{
		PhysicsPreparedBody2D p = default; PhysicsBodyReference2D reference = default;
		Check(PhysicsBodyPreparation2D.Prepare(obj.Transform,obj.GetComponent<Rigidbody2D>().Data,
			obj.GetComponent<Collider2D>().Data,out p) == .None &&
			scene.OwnedBodies2D.Create(obj,p,motion,out reference) == .None,"owned endpoint setup");
		return reference;
	}

	static void Refuse(Scene scene, GameObject obj, PhysicsJointResolutionError2D error,
		PhysicsAuthoringError2D detail = .None)
	{
		// Seed successful-looking output: every failure must clear it completely.
		PhysicsResolvedJoint2D result = .(); result.a.body = 123; result.prepared.distance = 99;
		PhysicsAuthoringError2D settings = .InvalidMass;
		Check(PhysicsJointResolution2D.Resolve(scene,obj,out result,out settings) == error &&
			result == default && settings == detail,"typed refusal clears all endpoint/settings outputs");
	}

	static void Resolution()
	{
		let scene = scope Scene(), peer = scope Scene();
		let a = Actor(scene,"joint owner"), b = Actor(scene,"joint target"), foreign = Actor(peer,"foreign");
		let joint = a.AddComponent<Joint2D>(); joint.ConnectedTo = b.GetComponent<Rigidbody2D>();
		a.Transform.Position = .(2,3,7); b.Transform.Position = .(2,3,-4);
		let spatial = a.AddComponent<Rigidbody>(); spatial.useGravity = false; a.AddComponent<BoxCollider>();
		// The coexisting 3D body is not the pose owner in this planar gate.
		a.Transform.physicsPoseOwner = .Physics2D;
		Refuse(null,a,.NotPlaying); Refuse(scene,a,.NotPlaying);
		scene.StartPlay(); peer.StartPlay();
		if (scene.Physics2D == null) { Check(false,"provider"); return; }
		spatial.EnsureBody();
		let va = a.Transform.Version, vb = b.Transform.Version;
		Refuse(scene,null,.InvalidOwner); Refuse(scene,foreign,.InvalidOwner); Refuse(scene,b,.InvalidOwner);
		Refuse(scene,a,.MissingBodyAssignment);
		let ra = Body(scene,a,.Static); var rb = Body(scene,b);
		PhysicsResolvedJoint2D resolved = default; PhysicsAuthoringError2D detail = .None;
		for (int kind < 5)
		{
			joint.kind = (.)kind;
			Check(PhysicsJointResolution2D.Resolve(scene,a,out resolved,out detail) == .None && detail == .None &&
				resolved.a == ra && resolved.b == rb && resolved.prepared.kind == (PhysicsJointKind2D)kind,
				"all kinds resolve in owning scene despite foreign Scene.Active");
			Check(a.Transform.Version == va && b.Transform.Version == vb && a.Transform.Position == .(2,3,7) &&
				b.Transform.Position == .(2,3,-4),"resolution preserves complete endpoint poses and versions");
			uint32 created = 0;
			Check(PhysicsJointCreation2D.Create(scene,resolved.a,resolved.b,resolved.prepared,out created) == .None &&
				scene.Physics2D.DestroyJoint(created),"resolved inputs compose with real provider creation/teardown");
		}
		joint.enabled = false; Refuse(scene,a,.DisabledJoint); joint.enabled = true;
		joint.connectedTo = .(); Refuse(scene,a,.InvalidEndpoint);
		joint.connectedTo = .(uint32.MaxValue); Refuse(scene,a,.InvalidEndpoint);
		joint.ConnectedTo = a.GetComponent<Rigidbody2D>(); Refuse(scene,a,.SameEndpoint);
		joint.ConnectedTo = b.GetComponent<Rigidbody2D>();
		scene.World.DeferBegin(); Refuse(scene,a,.DeferredWorld); scene.World.DeferEnd();
		let parent = scene.CreateGameObject("inactive ancestor"); b.Transform.SetParent(parent.Transform,true);
		parent.SetActive(false); Refuse(scene,a,.DisabledEndpoint); parent.SetActive(true);
		for (int side < 2)
		{
			let obj = side == 0 ? a : b;
			obj.GetComponent<Rigidbody2D>().enabled = false; Refuse(scene,a,.DisabledEndpoint);
			obj.GetComponent<Rigidbody2D>().enabled = true;
			// A body stays a valid endpoint without a collider.
			obj.GetComponent<Collider2D>().enabled = false;
			Check(PhysicsJointResolution2D.Resolve(scene,a,out resolved,out detail) == .None,"disabled collider keeps endpoint");
			obj.RemoveComponent<Collider2D>();
			Check(PhysicsJointResolution2D.Resolve(scene,a,out resolved,out detail) == .None,"removed collider keeps endpoint");
			obj.AddComponent<Collider2D>();
			obj.RemoveComponent<Rigidbody2D>(); Refuse(scene,a,.DisabledEndpoint); obj.AddComponent<Rigidbody2D>();
		}
		joint.schemaVersion = 2; Refuse(scene,a,.InvalidSettings,.UnsupportedSchema); joint.schemaVersion = 1;
		joint.kind = .Slider; joint.axis = .Zero; Refuse(scene,a,.InvalidSettings,.InvalidAxis); joint.axis = .(1,0);
		b.Transform.LocalScale = .(0,1,1); Refuse(scene,a,.InvalidSettings,.InvalidTransform); b.Transform.LocalScale = .One;
		Check(PhysicsJointResolution2D.Resolve(scene,a,out resolved,out detail) == .None,"repair resolves current data");
		let captured = resolved;
		Check(scene.OwnedBodies2D.Release(rb) == .None,"endpoint release");
		Refuse(scene,a,.MissingBodyAssignment); rb = Body(scene,b);
		uint32 created = 0;
		Check(PhysicsJointCreation2D.Create(scene,captured.a,captured.b,captured.prepared,out created) == .InvalidEndpoint && created == 0,
			"retained resolution cannot create against replaced assignment");
		Check(scene.Physics2D.SetMotion(rb.body,.Kinematic) &&
			PhysicsJointResolution2D.Resolve(scene,a,out resolved,out detail) == .None &&
			PhysicsJointCreation2D.Create(scene,resolved.a,resolved.b,resolved.prepared,out created) == .NoDynamicEndpoint,
			"resolution preserves saved dynamic choice; creation checks actual follower limitations");
		Check(scene.Physics2D.SetMotion(rb.body,.Dynamic),"restore dynamic endpoint");
		Check(a.Transform.Version == va && a.Transform.Position == .(2,3,7) && spatial.HasBody &&
			b.Transform.Position == .(2,3,-4) &&
			scene.OwnedBodies2D.Count == 2 && scene.Bodies2D.Count == 2,
			"resolution does not own/create bodies, flatten off-plane pose or remove spatial body");
		scene.World.Set<PhysicsBodyBinding2D>(b.Entity,.() { reference = ra });
		Refuse(scene,a,.MissingBodyAssignment);
		var stale = rb; stale.bindingGeneration++;
		scene.World.Set<PhysicsBodyBinding2D>(b.Entity,.() { reference = stale });
		Refuse(scene,a,.MissingBodyAssignment);
		scene.World.Set<PhysicsBodyBinding2D>(b.Entity,.() { reference = rb });
		Check(PhysicsJointResolution2D.Resolve(scene,a,out resolved,out detail) == .None,
			"repair mismatched entity/stale assignment without adopting corrupted binding");
		Check(scene.Physics2D.DestroyBody(rb.body),"external provider endpoint removal");
		Refuse(scene,a,.MissingBodyAssignment);
		scene.Destroy(b); Refuse(scene,a,.InvalidEndpoint);
	}

	static void Persistence()
	{
		let source = scope Scene(); let a = Actor(source,"persistent owner"), b = Actor(source,"persistent target");
		b.Transform.SetParent(a.Transform,false);
		let joint = a.AddComponent<Joint2D>(); joint.ConnectedTo = b.GetComponent<Rigidbody2D>();
		joint.kind = .Hinge; joint.limitEnabled = true; joint.minimum = -15; joint.maximum = 30;
		let text = scope String(); SceneSerializer.Save(source,text);
		let restored = scope Scene(); Check(SceneSerializer.Load(restored,text),"scene round trip");
		let owner = restored.Find("persistent owner"), target = restored.Find("persistent target");
		if (owner == null || target == null) { Check(false,"restored endpoints"); return; }
		let path = scope String(); path.AppendF("{}tallow-d3b-joint-resolution.tprefab",Path.GetTempPath(.. scope .()));
		defer { File.Delete(path); Prefab.ClearCache(); }
		Check(Prefab.Save(owner,path),"prefab save");
		let clone = Prefab.Create(restored,path);
		if (clone == null) { Check(false,"prefab instantiate"); return; }
		let copiedTarget = clone.GetComponent<Joint2D>().ConnectedTo.GameObject;
		restored.StartPlay();
		let originalA = Body(restored,owner,.Static), originalB = Body(restored,target);
		let copiedA = Body(restored,clone,.Static), copiedB = Body(restored,copiedTarget);
		PhysicsResolvedJoint2D resolved = default; PhysicsAuthoringError2D detail = .None;
		Check(PhysicsJointResolution2D.Resolve(restored,owner,out resolved,out detail) == .None &&
			resolved.a == originalA && resolved.b == originalB && Math.Abs(resolved.prepared.controls.maximum-30*Mathf.Deg2Rad) < 0.00001f,
			"reopened authored reference resolves fresh bodies and degree settings");
		Check(PhysicsJointResolution2D.Resolve(restored,clone,out resolved,out detail) == .None &&
			resolved.a == copiedA && resolved.b == copiedB && copiedB != originalB && copiedTarget != target,
			"instantiated prefab resolves remapped target rather than original body");
		restored.StopPlay(); Refuse(restored,clone,.NotPlaying);
		restored.StartPlay(); Refuse(restored,clone,.MissingBodyAssignment);
		let restartedA = Body(restored,clone,.Static), restartedB = Body(restored,copiedTarget);
		Check(PhysicsJointResolution2D.Resolve(restored,clone,out resolved,out detail) == .None &&
			resolved.a == restartedA && resolved.b == restartedB && resolved.a.worldGeneration != copiedA.worldGeneration,
			"restart resolves fresh scoped assignments without retaining provider IDs");
	}

	public static int Run()
	{
		sFailed = 0; Resolution(); Persistence();
		Console.WriteLine(scope $"D3b joint-resolution RESULT {(sFailed == 0 ? "PASS" : "FAIL")} (owner/follower selection pending)");
		return sFailed;
	}
}
