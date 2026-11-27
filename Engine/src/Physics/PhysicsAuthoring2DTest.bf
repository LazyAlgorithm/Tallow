using System;
using System.IO;

namespace Tallow;

static class PhysicsAuthoring2DTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D3b authored-data: {what}"); }
	}

	static void Persistence()
	{
		let scene = scope Scene();
		let actor = scene.CreateGameObject("authored mixed actor");
		let child = scene.CreateGameObject("authored joint target");
		child.Transform.SetParent(actor.Transform,false);
		actor.Transform.Position = .(2,3,7);
		actor.AddComponent<BoxCollider>();
		let spatial = actor.AddComponent<Rigidbody>(); spatial.mass = 9;
		let body = actor.AddComponent<Rigidbody2D>();
		let collider = actor.AddComponent<Collider2D>();
		let joint = actor.AddComponent<Joint2D>();
		let target = child.AddComponent<Rigidbody2D>();
		Check(body && collider && joint && target && body.mass == 1 && collider.halfExtents == Vector2(0.5f,0.5f) &&
			collider.mask == uint32.MaxValue && body.allowSleeping && joint.kind == .Hinge,
			"shared registry applies typed planar defaults");
		body.bodyType = .Kinematic; body.mass = 3; body.gravityScale = -2;
		body.linearDamping = 0.3f; body.angularDamping = 0.7f;
		body.allowSleeping = false; body.continuousCollision = true; body.freezeRotation = true;
		collider.shape = .Capsule; collider.center = .(0.25f,-0.5f);
		collider.halfExtents = .(2,3); collider.radius = 0.75f; collider.isTrigger = true;
		collider.membership = 0x80000000; collider.mask = 0;
		collider.friction = 1.25f; collider.bounciness = 0.8f;
		collider.frictionCombine = .Maximum; collider.restitutionCombine = .Multiply;
		joint.ConnectedTo = target; joint.kind = .Slider;
		joint.anchor = .(1,2); joint.connectedAnchor = .(-3,4); joint.axis = .(0,-2);
		joint.connectedAxis = .(0,3); joint.angle = 30; joint.connectedAngle = -45;
		joint.distance = 2; joint.stiffness = 3; joint.damping = 4; joint.collideConnected = true;
		joint.limitEnabled = true; joint.motorEnabled = true; joint.minimum = -2; joint.maximum = 5;
		joint.targetPosition = 1.5f; joint.targetVelocity = -3;
		joint.motorStiffness = 7; joint.motorDamping = 8; joint.maxForce = 9;
		Check(body.ValidationError == .None && collider.ValidationError == .None && joint.ValidationError == .None &&
			joint.ConnectedTo.GameObject == child,"valid settings and typed joint lookup");
		let entity = actor.Entity;
		int matches = 0;
		let query = scope Query<RigidbodyData, Rigidbody2DData>(scene.World);
		for (var chunk in query)
			for (let found in chunk.Entities) { Check(found == entity,"mixed query keeps original identity"); matches++; }
		Check(matches == 1 && actor.Entity == entity && actor.Components.Count == 1,
			"typed 2D/3D query matches one entity without proxy class components");
		collider.enabled = false;
		let saved = scope String(); SceneSerializer.Save(scene,saved);
		Check(saved.Contains("Tallow.Rigidbody2D") && saved.Contains("Tallow.Collider2D") && saved.Contains("Tallow.Joint2D") &&
			!saved.Contains("worldGeneration") && !saved.Contains("bindingGeneration"),"persistent named blocks exclude provider references");
		let restored = scope Scene();
		Check(SceneSerializer.Load(restored,saved),"load mixed scene");
		let loaded = restored.Find("authored mixed actor");
		if (loaded == null) { Check(false,"loaded actor"); return; }
		let again = scope String(); SceneSerializer.Save(restored,again);
		Check(saved == again,"all settings/disabled state/reference IDs survive canonical scene round trip");
		let configured = scope String(ProjectConfig.Physics2DBackendId);
		ProjectConfig.SetPhysics2DBackend("MissingAuthored2D");
		let missing = scope Scene();
		Check(SceneSerializer.Load(missing,saved),"missing provider retains typed authored components");
		let unavailable = missing.Find("authored mixed actor");
		let retained = scope String(); SceneSerializer.Save(missing,retained);
		Check(unavailable != null && unavailable.HasComponent<Rigidbody2D>() && unavailable.HasComponent<Collider2D>() &&
			unavailable.HasComponent<Joint2D>() && saved == retained,"provider absence does not discard or reinterpret settings");
		ProjectConfig.SetPhysics2DBackend(configured);
		Check(loaded.GetComponent<Rigidbody>().mass == 9 && loaded.GetComponent<Rigidbody2D>().mass == 3 &&
			!loaded.GetComponent<Collider2D>().enabled && loaded.Transform.Position == Vector3(2,3,7),
			"dimensions retain independent settings and off-plane pose");
		let loadedBody = loaded.GetComponent<Rigidbody2D>();
		Check(loadedBody.bodyType == .Kinematic && loadedBody.gravityScale == -2 &&
			loadedBody.linearDamping == 0.3f && loadedBody.angularDamping == 0.7f &&
			!loadedBody.allowSleeping && loadedBody.continuousCollision && loadedBody.freezeRotation,
			"all authored body fields restored rather than omitted by both serializers");
		let loadedCollider = loaded.GetComponent<Collider2D>();
		Check(loadedCollider.shape == .Capsule && loadedCollider.center == Vector2(0.25f,-0.5f) &&
			loadedCollider.halfExtents == Vector2(2,3) && loadedCollider.radius == 0.75f && loadedCollider.isTrigger &&
			loadedCollider.membership == 0x80000000 && loadedCollider.mask == 0 && loadedCollider.friction == 1.25f &&
			loadedCollider.bounciness == 0.8f && loadedCollider.frictionCombine == .Maximum &&
			loadedCollider.restitutionCombine == .Multiply,"all collider fields including unsigned high bits restored");
		let loadedJoint = loaded.GetComponent<Joint2D>();
		Check(loadedJoint.kind == .Slider && loadedJoint.ConnectedTo.GameObject == restored.Find("authored joint target") &&
			loadedJoint.anchor == Vector2(1,2) && loadedJoint.connectedAnchor == Vector2(-3,4) &&
			loadedJoint.axis == Vector2(0,-2) && loadedJoint.connectedAxis == Vector2(0,3) &&
			loadedJoint.angle == 30 && loadedJoint.connectedAngle == -45 && loadedJoint.distance == 2 &&
			loadedJoint.stiffness == 3 && loadedJoint.damping == 4 && loadedJoint.collideConnected &&
			loadedJoint.limitEnabled && loadedJoint.motorEnabled && loadedJoint.minimum == -2 && loadedJoint.maximum == 5 &&
			loadedJoint.targetPosition == 1.5f && loadedJoint.targetVelocity == -3 &&
			loadedJoint.motorStiffness == 7 && loadedJoint.motorDamping == 8 && loadedJoint.maxForce == 9,
			"all joint fields and reference restored without angular unit reinterpretation");
		let path = scope String(); path.AppendF("{}tallow-d3b-authored-data.tprefab",Path.GetTempPath(.. scope .()));
		defer { File.Delete(path); Prefab.ClearCache(); }
		Check(Prefab.Save(actor,path),"save actual prefab file");
		let clone = Prefab.Create(scene,path);
		Check(clone != null && clone != actor,"instantiate actual prefab");
		if (clone == null) return;
		let connected = clone.GetComponent<Joint2D>().ConnectedTo;
		Check(connected && connected.GameObject != child && connected.Transform.Parent == clone.Transform &&
			clone.GetComponent<Joint2D>().connectedTo.id != joint.connectedTo.id,
			"prefab remaps typed planar body reference inside copied hierarchy");
		Check(clone.GetComponent<Rigidbody2D>().mass == 3 && clone.GetComponent<Rigidbody>().mass == 9 &&
			!clone.GetComponent<Collider2D>().enabled,"prefab copies independent fields and enabled state");
		let version = actor.Transform.Version;
		Check(body.SimulationStatus == .SynchronizationPending && collider.SimulationStatus == .SynchronizationPending &&
			joint.SimulationStatus == .SynchronizationPending && actor.Transform.Version == version && scene.Bodies2D.Count == 0,
			"configuration-only checkpoint explicitly reports pending simulation without body or pose writes");
		actor.RemoveComponent<Rigidbody2D>();
		Check(!body && actor.HasComponent<Rigidbody>() && actor.HasComponent<Collider2D>() && actor.HasComponent<Joint2D>(),
			"removing planar settings preserves other components");
		scene.DestroyImmediate(connected.GameObject);
		Check(!clone.GetComponent<Joint2D>().ConnectedTo,"destroyed target invalidates common object reference");
	}

	static void Validation()
	{
		let scene = scope Scene(); let actor = scene.CreateGameObject("invalid configuration");
		let body = actor.AddComponent<Rigidbody2D>(); let collider = actor.AddComponent<Collider2D>();
		let joint = actor.AddComponent<Joint2D>();
		body.schemaVersion = 2; collider.schemaVersion = 0; joint.schemaVersion = -1;
		Check(body.ValidationError == .UnsupportedSchema && collider.ValidationError == .UnsupportedSchema &&
			joint.ValidationError == .UnsupportedSchema,"unsupported schema refuses preparation");
		body.schemaVersion = 1; collider.schemaVersion = 1; joint.schemaVersion = 1;
		body.mass = float.NaN;
		Check(body.ValidationError == .InvalidMass && body.mass.IsNaN,"nonfinite body value retained for repair");
		body.mass = 1; body.bodyType = (PhysicsMotion)99;
		Check(body.ValidationError == .InvalidMotion,"unknown shared motion rejected");
		body.bodyType = .Static; body.gravityScale = float.PositiveInfinity;
		Check(body.ValidationError == .InvalidGravity,"invalid gravity rejected for future motion transitions");
		body.gravityScale = -1; body.angularDamping = -1;
		Check(body.ValidationError == .InvalidDamping,"invalid damping rejected");
		collider.radius = 0;
		Check(collider.ValidationError == .InvalidGeometry,"inactive geometry fields remain valid for shape transitions");
		collider.radius = 1; collider.bounciness = 1.1f;
		Check(collider.ValidationError == .InvalidMaterial,"invalid material rejected");
		collider.bounciness = 0; collider.frictionCombine = (PhysicsMaterialCombine)99;
		Check(collider.ValidationError == .InvalidMaterial,"invalid shared combine enum rejected");
		collider.frictionCombine = .Average; collider.shape = (PhysicsShape2D)99;
		Check(collider.ValidationError == .InvalidShape,"unknown planar shape rejected");
		joint.kind = .Slider; joint.axis = .Zero;
		Check(joint.ValidationError == .InvalidAxis,"slider needs a finite nonzero axis");
		joint.axis = .(1,0); joint.minimum = 2; joint.maximum = 1;
		Check(joint.ValidationError == .InvalidControls,"inverted dormant limits rejected");
		joint.minimum = 0; joint.kind = .Rope; joint.motorEnabled = true;
		Check(joint.ValidationError == .InvalidControls,"unsupported rope motor rejected");
		joint.motorEnabled = false; joint.anchor.x = float.NaN;
		Check(joint.ValidationError == .InvalidAnchor,"nonfinite anchor rejected");
		let saved = scope String(); SceneSerializer.Save(scene,saved);
		let restored = scope Scene();
		Check(SceneSerializer.Load(restored,saved),"invalid configuration stays editable through persistence");
		let loaded = restored.Find("invalid configuration");
		Check(loaded != null && loaded.GetComponent<Rigidbody2D>().ValidationError == .InvalidDamping &&
			loaded.GetComponent<Collider2D>().ValidationError == .InvalidShape &&
			loaded.GetComponent<Joint2D>().ValidationError == .InvalidAnchor,"round trip does not silently repair invalid configuration");
		body.schemaVersion = 2;
		saved.Clear(); SceneSerializer.Save(scene,saved);
		Check(SceneSerializer.Load(restored,saved),"unsupported component revision stays inspectable");
		Check(restored.Find("invalid configuration").GetComponent<Rigidbody2D>().SimulationStatus == .UnsupportedSchema,
			"unsupported revision cannot report simulation readiness after reload");
	}

	public static int Run()
	{
		sFailed = 0; Persistence(); Validation();
		Console.WriteLine(scope $"D3b authored-data RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
