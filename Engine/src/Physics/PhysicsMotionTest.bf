using System;

namespace Tallow;

/// Provider transitions only. The shared-pose coordinator is not installed yet.
static class PhysicsMotionTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D3b body motion: {what}"); }
	}
	static bool Near(Vector3 a, Vector3 b) => (a-b).Length < 1.0e-4f;
	static void Step(PhysicsBackendWorld world)
	{
		world.BeginContactStep();
		world.Step(1.0f/60, var error, var ms);
		Check(error == 0, "step after transition");
	}
	static PhysicsBodyDesc Desc(PhysicsMotion motion, uint32 layer = 0, uint32 group = 0) => .() {
		motion = motion, rotation = .Identity, position = .(0,5,0),
		objectCode = PhysicsLayerTable.ObjectCode(motion == .Static ? PhysicsLayerTable.StaticClass : PhysicsLayerTable.MovingClass, (int32)layer, group),
		allowSleeping = true, gravityFactor = 1, overrideMass = true, mass = 2, friction = 0.5f,
		wantedId = uint32.MaxValue };
	static ShapeDesc Box => .() { kind = .Box, halfExtents = .(0.5f,0.5f,0.5f) };

	static void Transitions(PhysicsBackend provider, float scale)
	{
		PhysicsWorldSettings settings = .() { bodyCapacity = 64, bodyPairCapacity = 256, contactCapacity = 128,
			gravity = .(0,-9.81f,0), lengthScale = scale, minimumShapeExtent = 0.001f,
			contactEvents = true, separateWorldStates = 1 };
		let world = provider.CreateWorld(settings);
		Check(world != null, "create 3D provider world");
		if (world == null) return;
		defer delete world;
		for (int initial < 3)
		{
			let desc = Desc((PhysicsMotion)initial, 3, 1);
			let body = world.CreateBody(desc, Box);
			Check(body != uint32.MaxValue, "create each saved body type");
			if (body == uint32.MaxValue) continue;
			// Visit every directed pair, including transitions from originally
			// static bodies and repeated ownership exchanges on the same handle.
			for (int cycle < 4)
			{
				for (int target < 3)
				{
					let motion = (PhysicsMotion)((target + initial + cycle) % 3);
					PhysicsMotion actual = .Static;
					Check(world.SetBodyMotion(body,motion) == .None && world.GetBodyMotion(body,out actual) && actual == motion,
						"change effective motion without body recreation");
					let code = world.GetObjectCode(body);
					Check(PhysicsLayerTable.Layer(code) == 3 && PhysicsLayerTable.Group(code) == 1 &&
						PhysicsLayerTable.MotionClass(code) == (motion == .Static ? PhysicsLayerTable.StaticClass : PhysicsLayerTable.MovingClass),
						"motion class updates while project layer/world group survive");
					world.SetBodyPose(body,desc.position,.Identity,false);
					if (motion == .Dynamic)
					{
						world.SetBodyVelocities(body,.Zero,.Zero);
						world.AddImpulse(body,.(4,0,0));
						Check(Math.Abs(world.GetLinearVelocity(body).x-2) < 1.0e-3f, "authored mass survives type changes");
						let velocity = world.GetLinearVelocity(body);
						Check(world.SetBodyMotion(body,motion) == .None && Near(world.GetLinearVelocity(body),velocity),
							"same-type call preserves velocity");
						world.SetSleeping(body,true);
						Check(world.SetBodyMotion(body,motion) == .None && world.IsSleeping(body), "same-type call preserves sleep");
						world.ActivateBody(body);
						Step(world);
						Check(world.GetLinearVelocity(body).y < -0.1f, "restored dynamic body responds to gravity");
					}
					else if (motion == .Kinematic)
					{
						let targetPosition = desc.position + Vector3(0.1f,0.2f,0.3f);
						world.MoveKinematic(body,targetPosition,.Identity,1.0f/60);
						Step(world);
						world.GetBodyPose(body,var position,var rotation);
						Check(Near(position,targetPosition), "effective follower reaches kinematic target");
					}
					else
					{
						Step(world);
						world.GetBodyPose(body,var position,var rotation);
						Check(Near(position,desc.position), "static type stays fixed under gravity");
					}
				}
			}
			world.DestroyBody(body);
			Check(world.SetBodyMotion(body,.Dynamic) == .UnknownBody && !world.GetBodyMotion(body,var gone), "destroyed ID rejected before provider call");
		}

		world.SetGravity(.Zero);
		let desc = Desc(.Dynamic);
		let body = world.CreateBody(desc,Box);
		world.SetBodyVelocities(body,.(2,3,4),.(1,2,3));
		world.AddForce(body,.(600,0,0)); world.AddTorque(body,.(0,600,0));
		Check(world.SetBodyMotion(body,.Kinematic) == .None && Near(world.GetLinearVelocity(body),.Zero) &&
			Near(world.GetAngularVelocity(body),.Zero), "owner to follower clears velocities");
		// Set a pending target, then switch back before solving. It must not
		// leak into the new dynamic owner as a target, velocity or force.
		world.MoveKinematic(body,.(100,100,100),.Identity,1.0f/60);
		Check(world.SetBodyMotion(body,.Dynamic) == .None, "follower to owner");
		Step(world);
		world.GetBodyPose(body,var stationary,var q);
		Check(Near(stationary,desc.position) && Near(world.GetLinearVelocity(body),.Zero) &&
			Near(world.GetAngularVelocity(body),.Zero), "pending target/forces/torques do not leak across transition");
		let code = world.GetObjectCode(body);
		Check(world.SetBodyMotion(body,(PhysicsMotion)99) == .InvalidMotion && world.GetObjectCode(body) == code,
			"invalid motion leaves body and filters intact");
		world.PrepareQuery(uint32.MaxValue);
		PhysicsRayHit hit = default;
		Check(world.Raycast(.(0,10,0),.(0,-1,0),20,uint32.MaxValue,uint32.MaxValue,out hit) && hit.bodyId == body,
			"queries retain original handle after transitions");
		world.DestroyBody(body);

		let carrier = world.CreateBody(Desc(.Dynamic),Box);
		var passengerDesc = Desc(.Dynamic); passengerDesc.position.y = 7;
		let passenger = world.CreateBody(passengerDesc,Box);
		let joint = world.CreateJoint(.() { kind = .Ball, bodyA = carrier, bodyB = passenger,
			anchor = passengerDesc.position, axis = .(0,1,0) });
		Check(joint != null, "joint before effective motion transition");
		if (joint != null)
		{
			Check(world.SetBodyMotion(carrier,.Kinematic) == .None, "jointed body becomes follower");
			for (int tick < 60)
			{
				// Jolt's MoveKinematic sets velocity for one interval: the
				// coordinator must supply a target every tick, including holds.
				world.MoveKinematic(carrier,.(0.25f,5,0),.Identity,1.0f/60);
				Step(world);
			}
			world.GetBodyPose(passenger,var position,var rotation);
			Check(Near(position,.(0.25f,7,0)), "existing joint still constrains passenger to follower anchor");
			Check(world.SetBodyMotion(carrier,.Dynamic) == .None, "jointed follower resumes dynamic type");
			Step(world);
			world.DestroyJoint(joint);
		}
		world.DestroyBody(passenger); world.DestroyBody(carrier);

		var debris = Desc(.Dynamic); debris.debris = true;
		debris.objectCode = PhysicsLayerTable.ObjectCode(PhysicsLayerTable.DebrisClass,0);
		let debrisBody = world.CreateBody(debris,Box);
		Check(world.SetBodyMotion(debrisBody,.Static) == .None && world.SetBodyMotion(debrisBody,.Kinematic) == .None &&
			PhysicsLayerTable.MotionClass(world.GetObjectCode(debrisBody)) == PhysicsLayerTable.DebrisClass,
			"debris classification survives a static interval");
		world.Clear();
		Check(world.SetBodyMotion(debrisBody,.Dynamic) == .UnknownBody, "Clear forgets effective motion tracking");
	}

	public static int Run()
	{
		sFailed = 0;
		let jolt = PhysicsBackends.Find("Jolt",.Three);
		Check(jolt != null, "Jolt available");
		if (jolt != null) { Transitions(jolt,1); Transitions(jolt,0.01f); }
		let rapier = PhysicsBackends.Find("Rapier",.Three);
		if (rapier != null) Transitions(rapier,1);
		else Console.WriteLine("D3b Rapier3D motion runtime SKIP (archive not linked).");
		Console.WriteLine(scope $"D3b body-motion RESULT {(sFailed == 0 ? "PASS" : "FAIL")} (coordinator not installed)");
		return sFailed == 0 ? 0 : 1;
	}
}
