using System;

namespace Tallow;

extension Stampede2DPhysicsWorld
{
	public static class JointTest
	{
		const float Dt = 1.0f / 60;
		static int sPassed, sFailed;

		static void Check(bool ok, StringView what)
		{
			if (ok) sPassed++;
			else { sFailed++; Console.WriteLine(scope $"FAIL: {what}"); }
		}

		public static int Run(PhysicsBackend2D provider)
		{
			sPassed = sFailed = 0;
			let rapier = PhysicsBackends.Find("Rapier2D", .Two);
			Check(PhysicsBackends.Find(provider.Id, .Two) == provider &&
				PhysicsBackends.Find(provider.Id, .Three) == null &&
				PhysicsBackends.First(.Two) == (rapier ?? provider),
				"Stampede is registered for 2D and preserves Rapier's default when linked");
			PhysicsWorld2D w = provider.CreateWorld2D();
			PhysicsWorld2D other = provider.CreateWorld2D();
			defer { delete w; delete other; }
			Check(w != null && other != null && w != other && w.BackendProvider == provider &&
				other.BackendProvider == provider, "factory creates independent contract worlds");
			if (w != null && other != null)
			{
				Lifetime(w, other);
				Controls(w);
				FramesAndCollision(w);
				Distance(w);
			}
			Console.WriteLine(scope $"Stampede2D joints: {sPassed} passed, {sFailed} failed");
			return sFailed;
		}

		static uint32 Body(PhysicsWorld2D w, PhysicsMotion motion, Vector2 position = default, float angle = 0)
		{
			return w.CreateEmptyBody(.() { motion = motion, pose = .() { position = position, angle = angle } }, .());
		}

		static uint32 Joint(PhysicsWorld2D w, uint32 a, uint32 b, PhysicsJointKind2D kind)
			=> w.CreateJoint(a, b, kind, .Zero, .Zero, 0, 0, 0, false);

		static void Lifetime(PhysicsWorld2D w, PhysicsWorld2D other)
		{
			PhysicsPose2D pose = default;
			Check(w.SetGravity(.Zero), "joint lifetime gravity");
			let a = Body(w, .Static);
			let b = Body(w, .Dynamic, .(0, 0), 0.25f);
			let k = Body(w, .Kinematic);
			let foreign = Body(other, .Dynamic);
			Check(Joint(w, a, foreign, .Hinge) == 0 && Joint(w, a, k, .Fixed) == 0 &&
				Joint(w, b, b, .Slider) == 0 && Joint(w, 0, b, .Rope) == 0 && Joint(w, a, b, (.)99) == 0,
				"reject foreign, static/kinematic, self, missing and unknown kind");
			Check(w.CreateJoint(a, b, .Hinge, .(float.NaN, 0), .Zero, 0, 0, 0, false) == 0 &&
				w.CreateJoint(a, b, .Fixed, .Zero, .Zero, -1, 0, 0, false) == 0 &&
				w.CreateJoint(a, b, .Spring, .Zero, .Zero, 1, -1, 0, false) == 0 &&
				w.CreateJoint(a, b, .Rope, .Zero, .Zero, 1, 0, float.PositiveInfinity, false) == 0 &&
				w.CreateSliderJoint(a, b, .Zero, .Zero, .(1, 0), .(0, float.NaN), false) == 0,
				"reject invalid anchors and scalar parameters even when unused");
			Check(w.Step(Dt) && w.RefreshContacts(), "invalid joint creation leaves no pending insert");
			let fixedJoint = Joint(w, a, b, .Fixed);
			Check(fixedJoint != 0 && w.JointStatus(fixedJoint) == 1 && !w.RefreshContacts() &&
				w.GetPose(b, out pose) && pose.angle == 0.25f, "live fixed joint, pending insert and no teleport");
			Check(other.JointStatus(fixedJoint) == 0 && !other.DestroyJoint(fixedJoint) &&
				other.ConfigureJoint(fixedJoint, .()) == .InvalidJoint && w.JointStatus(b) == 0,
				"foreign joints and body tokens are not joint handles");
			Check(Step(w, 120) && w.GetPose(b, out pose) && Math.Abs(pose.angle) < 0.003f,
				"generic fixed joint uses zero local angles");
			Check(w.SetMotion(b, .Kinematic) && w.Step(Dt) && w.JointStatus(fixedJoint) == 1 &&
				w.SetMotion(b, .Dynamic), "motion changes retain existing joints");
			let slider = w.CreateSliderJoint(a, b, .Zero, .Zero, .(1e-35f, 0), .(float.MaxValue, 0), true);
			let hinge = Joint(w, b, k, .Hinge);
			Check(slider != 0 && hinge != 0 && w.ConfigureJoint(slider, .()) == .None &&
				w.ConfigureJoint(hinge, .()) == .None, "extreme finite axes and multiple incident joints");
			Check(w.DestroyJoint(slider) && !w.DestroyJoint(slider) && w.JointStatus(slider) == 0 &&
				w.ConfigureJoint(slider, .()) == .InvalidJoint, "destroy once and cancel the queued edit");
			Check(w.DestroyBody(b) && w.JointStatus(fixedJoint) == 0 && w.JointStatus(hinge) == 0 &&
				!w.DestroyJoint(hinge) && w.ConfigureJoint(hinge, .()) == .InvalidJoint &&
				Joint(w, a, b, .Fixed) == 0 && w.Step(Dt), "endpoint teardown retires every joint and edit");
			let replacement = Body(w, .Dynamic);
			let next = Joint(w, a, replacement, .Hinge);
			Check(next != 0 && next != hinge && next != slider && next != fixedJoint &&
				w.DestroyBody(a) && w.JointStatus(next) == 0 && w.DestroyBody(k) && w.DestroyBody(replacement),
				"slot reuse and cascade from either endpoint");
		}

		static void Controls(PhysicsWorld2D w)
		{
			PhysicsPose2D pose = default;
			let a = Body(w, .Static);
			let b = Body(w, .Dynamic);
			let hinge = Joint(w, a, b, .Hinge);
			Check(hinge != 0 && w.Step(Dt) && w.SleepOperation(b, 0), "sleep before configuring the hinge");
			PhysicsJointControls2D c = .() { limitEnabled = 1, motorEnabled = 1, minimum = -0.2f,
				maximum = 0.3f, targetVelocity = 2, damping = 20, maxForce = 100 };
			Check(w.ConfigureJoint(hinge, c) == .None && w.SleepOperation(b, 2),
				"complete valid edit leaves the body asleep until the solve");
			PhysicsJointControls2D[8] invalid = .(c, c, c, c, c, c, c, c);
			invalid[0].limitEnabled = -1;
			invalid[1].motorEnabled = 2;
			invalid[2].minimum = 1;
			invalid[3].maximum = float.PositiveInfinity;
			invalid[4].targetPosition = float.NaN;
			invalid[5].targetVelocity = float.PositiveInfinity;
			invalid[6].stiffness = -1;
			invalid[7].maxForce = -1;
			for (let bad in invalid)
			{
				Check(w.ConfigureJoint(hinge, bad) == .InvalidSettings && w.SleepOperation(b, 2),
					"invalid update preserves queued controls and sleep");
			}
			c.motorEnabled = c.limitEnabled = 0;
			c.damping = -1;
			Check(w.ConfigureJoint(hinge, c) == .InvalidSettings && !w.Step(0) && w.SleepOperation(b, 2),
				"disabled controls and invalid steps preserve the queued edit");
			Check(w.Step(Dt) && !w.SleepOperation(b, 2), "valid solve wakes the edited hinge");
			Check(Step(w, 180) && w.GetPose(b, out pose) && Math.Abs(pose.angle - 0.3f) < 0.02f,
				"rejected edits leave the queued limits and motor in effect");
			Check(w.ConfigureJoint(hinge, .()) == .None && w.Step(Dt) &&
				w.Push(b, 3, .(1, 0)) && Step(w, 12) && w.GetPose(b, out pose) && pose.angle > 0.35f,
				"one edit disables both motor and limits");
			Check(w.DestroyBody(a) && w.DestroyBody(b), "control test teardown");
		}

		static void FramesAndCollision(PhysicsWorld2D w)
		{
			let a = Body(w, .Static);
			PhysicsBodyDesc2D desc = .() { shape = .Circle, radius = 0.25f, motion = .Dynamic,
				pose = .() { position = .(1, 1), angle = Math.PI_f / 2 } };
			let b = w.CreateBody(desc);
			let fixedJoint = w.CreateFixedJoint(a, b, .() { position = .(1, 0), angle = 0.4f },
				.() { position = .(-1, 0), angle = 0.4f - Math.PI_f / 2 }, false);
			PhysicsPose2D pose = default;
			Check(fixedJoint != 0 && w.Push(b, 1, .(1, 2)) && Step(w, 120) && w.GetPose(b, out pose) &&
				Math.Abs(pose.position.x - 1) < 0.003f && Math.Abs(pose.position.y - 1) < 0.003f &&
				Math.Abs(pose.angle - Math.PI_f / 2) < 0.003f, "both fixed frames contribute to the constrained pose");
			Check(w.DestroyBody(a) && w.DestroyBody(b), "frame test teardown");

			desc.pose = default;
			desc.motion = .Static;
			let solid = w.CreateBody(desc);
			desc.motion = .Dynamic;
			let moving = w.CreateBody(desc);
			let hinge = w.CreateJoint(solid, moving, .Hinge, .Zero, .Zero, 0, 0, 0, true);
			Check(hinge != 0 && w.Step(Dt) && w.PairTouching(solid, moving, false),
				"collide-connected allows the joint's bodies to touch");
			Check(w.DestroyBody(solid) && w.DestroyBody(moving), "connected bodies teardown");
		}

		static void Distance(PhysicsWorld2D w)
		{
			PhysicsPose2D pose = default;
			let a = Body(w, .Static);
			let b = Body(w, .Dynamic, .(0, -1));
			Check(w.SetGravity(.(0, -10)), "distance joint gravity");
			let rope = w.CreateJoint(a, b, .Rope, .Zero, .Zero, 2, 0, 0, false);
			Check(rope != 0 && w.ConfigureJoint(rope, .()) == .UnsupportedKind && w.Step(Dt) &&
				w.GetPose(b, out pose) && Math.Abs(pose.position.y + 1) < 0.02f, "rope stays slack below its maximum");
			Check(Step(w, 240) && w.GetPose(b, out pose) && Math.Abs(pose.position.y + 2) < 0.02f &&
				w.DestroyJoint(rope), "rope holds its maximum length");
			Check(w.SetPose(b, .() { position = .(0, -1) }) && w.SetVelocity(b, .()), "reset for spring");
			let spring = w.CreateJoint(a, b, .Spring, .Zero, .Zero, 1, 50, 10, false);
			Check(spring != 0 && w.ConfigureJoint(spring, .()) == .UnsupportedKind && Step(w, 600) &&
				w.GetPose(b, out pose) && Math.Abs(pose.position.y + 1.2f) < 0.02f,
				"spring settles at rest length plus mass times gravity over stiffness");
		}

		static bool Step(PhysicsWorld2D w, int count)
		{
			for (int i = 0; i < count; i++)
				if (!w.Step(Dt)) return false;
			return true;
		}
	}
}
