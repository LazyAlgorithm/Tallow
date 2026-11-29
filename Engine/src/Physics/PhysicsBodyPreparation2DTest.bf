using System;

namespace Tallow;

static class PhysicsBodyPreparation2DTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D3b body-preparation: {what}"); }
	}

	static void ConfigurationAndSimulation(PhysicsBackend2D provider)
	{
		let scene = scope Scene();
		let parent = scene.CreateGameObject("reflected parent").Transform;
		let actor = scene.CreateGameObject("prepared mixed body");
		actor.Transform.SetParent(parent,false);
		parent.LocalScale = .(-2,2,3);
		parent.LocalRotation = PhysicsPoseMath.PlanarRotation(0.3f);
		actor.Transform.LocalPosition = .(2,3,7);
		actor.Transform.LocalRotation = PhysicsPoseMath.PlanarRotation(0.6f);
		let spatial = actor.AddComponent<Rigidbody>(); spatial.mass = 17;
		let body = actor.AddComponent<Rigidbody2D>();
		let collider = actor.AddComponent<Collider2D>();
		body.mass = 4; body.gravityScale = -2; body.linearDamping = 0.3f; body.angularDamping = 0.7f;
		body.allowSleeping = false; body.continuousCollision = true; body.freezeRotation = true;
		collider.center = .(0.25f,-0.75f); collider.halfExtents = .(1,0.5f); collider.radius = 0.2f;
		collider.membership = 0x80000000; collider.mask = 0; collider.friction = 0.8f; collider.bounciness = 0.6f;
		collider.frictionCombine = .Maximum; collider.restitutionCombine = .Multiply;
		let saved = scope String(); SceneSerializer.Save(scene,saved);
		let loaded = scope Scene();
		Check(SceneSerializer.Load(loaded,saved),"load authored settings before preparing actual simulation");
		let restored = loaded.Find("prepared mixed body");
		if (restored == null) { Check(false,"restored body"); return; }
		let rb = restored.GetComponent<Rigidbody2D>(); let col = restored.GetComponent<Collider2D>();
		let transform = restored.Transform;
		let version = transform.Version, position = transform.Position, rotation = transform.Rotation, scale = transform.LocalScale;
		PhysicsPreparedBody2D prepared = default;
		Check(PhysicsBodyPreparation2D.Prepare(transform,rb.Data,col.Data,out prepared) == .None &&
			Math.Abs(prepared.localAngle) > 0.1f,"preserves collider-local angle under reflected ancestor");
		Check(prepared.settings.mass == 4 && prepared.settings.gravityScale == -2 &&
			prepared.settings.linearDamping == 0.3f && prepared.settings.angularDamping == 0.7f &&
			prepared.settings.allowSleep == 0 && prepared.settings.continuous == 1 && prepared.settings.freezeRotation == 1 &&
			prepared.settings.membership == 0x80000000 && prepared.settings.mask == 0 &&
			prepared.settings.friction == 0.8f && prepared.settings.restitution == 0.6f &&
			prepared.frictionCombine == .Maximum && prepared.restitutionCombine == .Multiply,
			"nondefault persistent body/filter/material fields all reach provider inputs");
		let world = provider.CreateWorld2D();
		if (world == null) { Check(false,"world creation"); return; }
		defer delete world;
		Check(world.SetGravity(.(0,-10)),"simulation gravity");
		for (int shape < 3) for (int motion < 3)
		{
			col.shape = (.)shape; col.isTrigger = shape == 1; rb.bodyType = (.)motion;
			Check(PhysicsBodyPreparation2D.Prepare(transform,rb.Data,col.Data,out prepared) == .None,
				"prepare each primitive and saved motion");
			let id = world.CreateConfiguredBody(prepared.body,prepared.center,prepared.settings,prepared.localAngle);
			Check(id != 0 && world.SetFrictionCombine(id,prepared.frictionCombine) &&
				world.SetRestitutionCombine(id,prepared.restitutionCombine),"consume complete prepared body including combine rules");
			let center = transform.TransformPoint(.(col.center.x,col.center.y,0));
			let up = transform.LocalToWorld.Up.Normalized;
			let extent = shape == 0 ? 1.0f : shape == 1 ? 0.4f : 1.4f;
			PhysicsQueryHit2D hit = default;
			Check(world.RaycastHit(.(center.x+up.x*5,center.y+up.y*5),.(-up.x,-up.y),10,
				0x80000000,0,true,out hit) && hit.body == id && Math.Abs(hit.distance-(5-extent)) < 0.001f &&
				!world.RaycastHit(.(center.x+up.x*5,center.y+up.y*5),.(-up.x,-up.y),10,1,0,true,out hit),
				"live queries retain scaled geometry, signed offset, local angle and high membership independently of zero pair mask");
			Check(world.RaycastHit(.(center.x+up.x*5,center.y+up.y*5),.(-up.x,-up.y),10,
				0x80000000,0,false,out hit) == !col.isTrigger,"saved trigger classification reaches provider");
			let status = world.BodyStatus(id);
			Check((status & (rb.bodyType == .Dynamic ? 4 : rb.bodyType == .Kinematic ? 8 : 16)) != 0 &&
				(status & 2) != 0,"saved motion and CCD reach provider");
			PhysicsVelocity2D velocity = default;
			if (rb.bodyType == .Dynamic)
			{
				Check(!world.SleepOperation(id,0) && world.Push(id,1,.(8,0)) && world.GetVelocity(id,out velocity) &&
					Math.Abs(velocity.linear.x-2) < 0.001f,"authored sleep policy and mass affect actual body");
				Check(world.SetVelocity(id,.() { linear = .Zero, angular = 4 }) && world.Step(1.0f/60) &&
					world.GetVelocity(id,out velocity) && velocity.linear.y > 0.3f && velocity.angular == 0,
					"signed gravity and rotation lock affect actual solve");
			}
			else Check(!world.Push(id,1,.(8,0)),"nondynamic saved types reject impulses");
			Check(world.DestroyBody(id) && world.BodyStatus(id) == -1,"prepared body teardown");
		}
		Check(transform.Position == position && transform.Rotation == rotation && transform.LocalScale == scale &&
			transform.Version == version && restored.GetComponent<Rigidbody>().mass == 17 && loaded.Bodies2D.Count == 0 &&
			rb.SimulationStatus == .SynchronizationPending,"preparation/manual provider solves never register ECS ownership or write shared pose");
	}

	static void Errors()
	{
		let scene = scope Scene(); let actor = scene.CreateGameObject("preparation errors");
		Rigidbody2DData body = .(); Collider2DData collider = .();
		PhysicsPreparedBody2D prepared = default;
		for (int scenario < 9)
		{
			body = .(); collider = .(); actor.Transform.LocalScale = .One; actor.Transform.LocalRotation = .Identity;
			Check(PhysicsBodyPreparation2D.Prepare(actor.Transform,body,collider,out prepared) == .None,"valid retry prepares anew");
			PhysicsAuthoringError2D expected = .None;
			switch (scenario)
			{
			case 0: body.schemaVersion = 2; expected = .UnsupportedSchema;
			case 1: body.mass = float.NaN; expected = .InvalidMass;
			case 2: collider.schemaVersion = 2; expected = .UnsupportedSchema;
			case 3: collider.friction = -1; expected = .InvalidMaterial;
			case 4: actor.Transform.LocalScale = .(0,1,1); expected = .InvalidTransform;
			case 5: actor.Transform.LocalRotation = Quaternion.Euler(20,0,0); expected = .UnsupportedFrame;
			case 6: collider.shape = .Circle; actor.Transform.LocalScale = .(2,1,1); expected = .UnsupportedScale;
			case 7: collider.center.x = float.MaxValue; actor.Transform.LocalScale = .(2,2,1); expected = .InvalidGeometry;
			case 8: actor.Transform.SetParent(scene.CreateGameObject("singular parent").Transform,false);
				actor.Transform.Parent.LocalScale = .(0,1,1); expected = .InvalidParent;
			}
			Check(PhysicsBodyPreparation2D.Prepare(actor.Transform,body,collider,out prepared) == expected &&
				prepared == default,"typed failure clears previously valid complete output");
		}
		Check(PhysicsBodyPreparation2D.Prepare(null,.(),.(),out prepared) == .InvalidTransform && prepared == default,
			"missing Transform rejected without partial settings");
	}

	public static int Run(PhysicsBackend2D provider)
	{
		sFailed = 0; ConfigurationAndSimulation(provider); Errors();
		Console.WriteLine(scope $"D3b body-preparation RESULT {(sFailed == 0 ? "PASS" : "FAIL")} (synchronizer/coordinator not installed)");
		return sFailed;
	}
}
