using System;

namespace Tallow;

static class PhysicsJointPreparation2DTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D3b joint-preparation: {what}"); }
	}
	static bool Near(float a, float b) => Math.Abs(a-b) < 1.0e-4f;
	static bool Near(Vector2 a, Vector2 b) => Near(a.x,b.x) && Near(a.y,b.y);

	// Explicit consumption of prepared inputs, not an authored runtime system.
	static uint32 Create(PhysicsWorld2D world, uint32 a, uint32 b, PhysicsPreparedJoint2D p)
	{
		if (p.kind == .Fixed) return world.CreateFixedJoint(a,b,p.frameA,p.frameB,p.collideConnected);
		if (p.kind == .Slider) return world.CreateSliderJoint(a,b,p.frameA.position,p.frameB.position,p.axisA,p.axisB,p.collideConnected);
		return world.CreateJoint(a,b,p.kind,p.frameA.position,p.frameB.position,p.distance,p.stiffness,p.damping,p.collideConnected);
	}

	static void Frames()
	{
		let scene = scope Scene();
		let parent = scene.CreateGameObject("reflected joint parent").Transform;
		parent.LocalScale = .(-2,2,3); parent.LocalRotation = PhysicsPoseMath.PlanarRotation(0.3f);
		let a = scene.CreateGameObject("joint A").Transform, b = scene.CreateGameObject("joint B").Transform;
		a.SetParent(parent,false); a.LocalRotation = PhysicsPoseMath.PlanarRotation(0.6f); a.LocalPosition = .(2,3,7);
		b.LocalScale = .(3,-4,2); b.LocalRotation = PhysicsPoseMath.PlanarRotation(-0.7f); b.LocalPosition = .(-5,6,9);
		let versionA = a.Version, versionB = b.Version, positionA = a.Position, positionB = b.Position;
		Joint2DData data = .(); data.anchor = .(0.25f,-0.75f); data.connectedAnchor = .(-0.5f,0.2f);
		data.angle = 37; data.connectedAngle = -63; data.axis = .(3,-4); data.connectedAxis = .(-7,2);
		data.distance = 3; data.stiffness = 11; data.damping = 7; data.collideConnected = true;
		data.minimum = -30; data.maximum = 60; data.targetPosition = 45; data.targetVelocity = 180;
		data.motorStiffness = 9; data.motorDamping = 13; data.maxForce = 123;
		for (int kind < 5)
		{
			data.kind = (.)kind; data.limitEnabled = kind == 1 || kind == 2; data.motorEnabled = data.limitEnabled;
			PhysicsPreparedJoint2D p = default;
			Check(PhysicsJointPreparation2D.Prepare(a,b,data,out p) == .None,"all joint kinds prepare independent frames");
			let wa = a.TransformPoint(.(data.anchor.x,data.anchor.y,0));
			let wb = b.TransformPoint(.(data.connectedAnchor.x,data.connectedAnchor.y,0));
			PhysicsPoseMath.CaptureTransform(a,false,0,var sa); PhysicsPoseMath.CaptureTransform(b,false,0,var sb);
			let pa = PhysicsPoseMath.PlanarRotation(sa.angle)*Vector3(p.frameA.position.x,p.frameA.position.y,0)+a.Position;
			let pb = PhysicsPoseMath.PlanarRotation(sb.angle)*Vector3(p.frameB.position.x,p.frameB.position.y,0)+b.Position;
			Check(Near(.(pa.x,pa.y),.(wa.x,wa.y)) && Near(.(pb.x,pb.y),.(wb.x,wb.y)),"signed scaled anchors agree with full independent TransformPoint");
			let da = kind == 2 ? data.axis : Vector2(Math.Cos(data.angle*Mathf.Deg2Rad),Math.Sin(data.angle*Mathf.Deg2Rad));
			let db = kind == 2 ? data.connectedAxis : Vector2(Math.Cos(data.connectedAngle*Mathf.Deg2Rad),Math.Sin(data.connectedAngle*Mathf.Deg2Rad));
			let ea = (a.LocalToWorld.Right*da.x+a.LocalToWorld.Up*da.y).Normalized;
			let eb = (b.LocalToWorld.Right*db.x+b.LocalToWorld.Up*db.y).Normalized;
			let actualA = PhysicsPoseMath.PlanarRotation(sa.angle)*Vector3(p.axisA.x,p.axisA.y,0);
			let actualB = PhysicsPoseMath.PlanarRotation(sb.angle)*Vector3(p.axisB.x,p.axisB.y,0);
			Check(Near(.(actualA.x,actualA.y),.(ea.x,ea.y)) && Near(.(actualB.x,actualB.y),.(eb.x,eb.y)) &&
				Near(Math.Cos(p.frameA.angle),p.axisA.x) && Near(Math.Sin(p.frameB.angle),p.axisB.y),"independent axes and fixed frames preserve reflected world directions");
			let units = kind == 1 ? Mathf.Deg2Rad : 1.0f;
			Check(p.kind == data.kind && p.distance == 3 && p.stiffness == 11 && p.damping == 7 && p.collideConnected &&
				p.controls.limitEnabled == (data.limitEnabled ? 1 : 0) && p.controls.motorEnabled == (data.motorEnabled ? 1 : 0) &&
				Near(p.controls.minimum,-30*units) && Near(p.controls.maximum,60*units) && Near(p.controls.targetPosition,45*units) &&
				Near(p.controls.targetVelocity,180*units) && p.controls.stiffness == 9 && p.controls.damping == 13 && p.controls.maxForce == 123,
				"all settings preserved with only hinge coordinate units converted");
		}
		Check(a.Version == versionA && b.Version == versionB && a.Position == positionA && b.Position == positionB &&
			scene.Bodies2D.Count == 0 && data.angle == 37 && data.targetVelocity == 180,"preparation leaves poses, authored degrees and membership untouched");
	}

	static void Simulation(PhysicsBackend2D provider)
	{
		let scene = scope Scene(); let a = scene.CreateGameObject("anchor").Transform, b = scene.CreateGameObject("moving").Transform;
		let joint = a.GameObject.AddComponent<Joint2D>();
		a.GameObject.AddComponent<Rigidbody2D>(); b.GameObject.AddComponent<Rigidbody2D>();
		joint.ConnectedTo = b.GameObject.GetComponent<Rigidbody2D>();
		joint.minimum = -30; joint.maximum = 60; joint.targetVelocity = 180;
		joint.motorDamping = 20; joint.maxForce = 100; joint.limitEnabled = true; joint.motorEnabled = true;
		let text = scope String(); SceneSerializer.Save(scene,text);
		let restored = scope Scene(); Check(SceneSerializer.Load(restored,text),"load authored joint settings before provider preparation");
		let loaded = restored.Find("anchor").GetComponent<Joint2D>();
		Joint2DData data = loaded.Data;
		Check(loaded.ConnectedTo.GameObject == restored.Find("moving"),"joint endpoint survives scene persistence");
		for (int kind < 5)
		{
			let world = provider.CreateWorld2D();
			if (world == null) { Check(false,"world creation"); return; }
			defer delete world; Check(world.SetGravity(.Zero),"independent joint world gravity");
			a.SetPositionAndRotation(.(2,3,7),.Identity); a.LocalScale = .(2,3,1);
			b.SetPositionAndRotation(.(2,3,9),.Identity); b.LocalScale = .(4,5,1);
			data.kind = (.)kind; data.anchor = .Zero; data.connectedAnchor = .Zero;
			data.limitEnabled = kind == 1 || kind == 2; data.motorEnabled = data.limitEnabled;
			data.axis = .(0,3); data.connectedAxis = .(7,0);
			if (kind == 0)
			{
				data.anchor = .(1,0); data.angle = 90; data.connectedAngle = 0;
				b.Position = .(4,3,9);
			}
			if (kind == 0 || kind == 2) b.Rotation = PhysicsPoseMath.PlanarRotation(Math.PI_f/2);
			if (kind == 2) { data.minimum = -0.3f; data.maximum = 0.4f; data.targetVelocity = 2; }
			if (kind == 1) { data.minimum = -30; data.maximum = 60; data.targetVelocity = 180; }
			PhysicsPreparedJoint2D p = default;
			Check(PhysicsJointPreparation2D.Prepare(a,b,data,out p) == .None,"prepare persisted joint with live endpoint frames");
			PhysicsBodyDesc2D ba = .(), bb = .();
			ba.pose.position = .(a.Position.x,a.Position.y); bb.pose.position = .(b.Position.x,b.Position.y);
			bb.pose.angle = kind == 0 || kind == 2 ? Math.PI_f/2 : 0; bb.motion = .Dynamic;
			let ia = world.CreateBody(ba), ib = world.CreateBody(bb);
			let id = Create(world,ia,ib,p);
			Check(id != 0,"all prepared joint kinds create successfully");
			if (kind == 1 || kind == 2) Check(world.ConfigureJoint(id,p.controls) == .None,"prepared controls accepted by provider");
			if (kind == 0) Check(world.Push(ib,1,.(1,2)),"fixed test impulse");
			for (int tick < 240) Check(world.Step(1.0f/60),"prepared joint solve");
			PhysicsPose2D pose = default; Check(world.GetPose(ib,out pose) && pose.angle.IsFinite,"joint readback");
			if (kind == 0) Check(Near(pose.position,.(4,3)) && Near(pose.angle,Math.PI_f/2),"prepared fixed frames constrain independent scaled anchors and relative rotation");
			if (kind == 1) Check(Math.Abs(pose.angle-60*Mathf.Deg2Rad) < 0.02f,"persisted degree motor reaches radian hinge limit");
			if (kind == 2) Check(Math.Abs(pose.position.y-3.4f) < 0.02f && Math.Abs(pose.position.x-2) < 0.002f &&
				Near(pose.angle,Math.PI_f/2),"prepared independent slider axes constrain travel in world metres");
			Check(world.DestroyBody(ib) && !world.DestroyJoint(id) && world.DestroyBody(ia),"endpoint teardown retires prepared joint");
		}
	}

	static void Errors()
	{
		let scene = scope Scene(); let a = scene.CreateGameObject("A").Transform, b = scene.CreateGameObject("B").Transform;
		PhysicsPreparedJoint2D p = default;
		for (int scenario < 9)
		{
			Joint2DData data = .(); a.LocalScale = .One; b.LocalScale = .One; b.LocalRotation = .Identity;
			Check(PhysicsJointPreparation2D.Prepare(a,b,data,out p) == .None,"valid retry");
			PhysicsAuthoringError2D expected = .None;
			switch (scenario)
			{
			case 0: data.schemaVersion = 2; expected = .UnsupportedSchema;
			case 1: data.anchor.x = float.NaN; expected = .InvalidAnchor;
			case 2: data.kind = .Slider; data.connectedAxis = .Zero; expected = .InvalidAxis;
			case 3: data.minimum = 2; data.maximum = 1; expected = .InvalidControls;
			case 4: a.LocalScale = .(0,1,1); expected = .InvalidTransform;
			case 5: b.LocalRotation = Quaternion.Euler(20,0,0); expected = .UnsupportedFrame;
			case 6: data.connectedAnchor.x = float.MaxValue; b.LocalScale = .(2,2,1); expected = .InvalidAnchor;
			case 7: data.kind = .Spring; data.motorEnabled = true; expected = .InvalidControls;
			case 8: b.SetParent(scene.CreateGameObject("singular").Transform,false); b.Parent.LocalScale = .(0,1,1); expected = .InvalidParent;
			}
			Check(PhysicsJointPreparation2D.Prepare(a,b,data,out p) == expected && p == default,"typed failure clears full previously valid output");
		}
		Check(PhysicsJointPreparation2D.Prepare(null,a,.(),out p) == .InvalidTransform && p == default,"missing endpoint rejected transactionally");
	}

	public static int Run(PhysicsBackend2D provider)
	{
		sFailed = 0; Frames(); Simulation(provider); Errors();
		Console.WriteLine(scope $"D3b joint-preparation RESULT {(sFailed == 0 ? "PASS" : "FAIL")} (automatic joint synchronization/pose coordinator pending)");
		return sFailed;
	}
}
