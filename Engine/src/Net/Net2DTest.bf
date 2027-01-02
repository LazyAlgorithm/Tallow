using System;
using System.Collections;
using System.IO;

namespace Tallow;

/// `--net2d-test`: no window. A host and two clients play one 2D physics scene in one process over loopback with
/// delay, jitter and loss, on each linked 2D engine, with prediction and then in lockstep: three players run and jump
/// through a stack of crates beside a hinge pendulum and a lift only the server moves. Checks that a client's own
/// player answers its controls the same tick, joints hold through replays, contact callbacks pair up and never come
/// from a replayed tick, everyone agrees once things settle, and lockstep hashes match; and that sprites, lights,
/// animators and tiles changed by scripts look the same everywhere with nothing but a Network Identity.
static class Net2DTest
{
	const int32 PlayTicks = 900, SettleTicks = 240, Crates = 10;

	static int sFailed;
	/// The same game with 3D bodies, to tell 2D's faults from networking's own.
	static bool s3D;
	static bool sStop;
	static String sWhat = new .() ~ delete _;

	static void Check(bool ok, StringView what)
	{
		Console.WriteLine(scope $"net2d {sWhat}: {(ok ? "ok" : "FAIL")} {what}");
		if (!ok)
			sFailed++;
	}

	/// Runs and jumps by setting its Rigidbody2D's velocity; the controls are a fixed pattern for each player.
	[Component]
	public class Runner : NetworkBehaviour
	{
		/// This machine's own counts. Held in an object, so that lockstep neither rewinds nor compares them.
		public class Counts
		{
			public int32 ticks, enters, exits, fromReplay;
		}
		public Counts counts = new .() ~ delete _;

		public override void GatherInput(ref NetInput input)
		{
			counts.ticks++;
			if (sStop)
				return;
			let phase = counts.ticks + Identity.ownerId * 37;
			input.moveX = ((phase / 80) % 2 == 0) ? 1 : -1;
			input.SetButton(0, phase % 50 < 3);
		}

		public override void Simulate(NetInput input, float deltaTime)
		{
			if (s3D)
			{
				var rigid = GetComponent<Rigidbody>();
				var speed = rigid.Velocity;
				speed.x = input.moveX * 4;
				if (input.GetButton(0) && Scene.Physics.Raycast(Transform.Position - Vector3(0, 0.46f, 0), .(0, -1, 0), 0.15f, ?))
					speed.y = 5;
				rigid.Velocity = speed;
				return;
			}
			let body = Physics2D.BodyOf(GameObject);
			let world = Scene.Physics2D;
			PhysicsVelocity2D velocity = default;
			if (body == 0 || !world.GetVelocity(body, out velocity))
				return;
			velocity.linear.x = input.moveX * 4;
			if (input.moveX != 0)
			{
				GetComponent<SpriteRenderer>().flipX = input.moveX < 0;
				GetComponent<Animator2D>().SetFloat("speed", input.moveX < 0 ? 0 : 1);
			}
			let at = Transform.Position;
			if (input.GetButton(0) && world.RaycastHit(.(at.x, at.y), .(0, -1), 0.6f, uint32.MaxValue, body, false, ?))
				velocity.linear.y = 5;
			world.SetVelocity(body, velocity);
		}

		void Note(ref int32 count)
		{
			count++;
			if (Scene.Network.Replaying)
				counts.fromReplay++;
		}
		public override void OnCollisionEnter(Collision collision) => Note(ref counts.enters);
		public override void OnCollisionExit(Collision collision) => Note(ref counts.exits);
		public override void OnCollisionEnter2D(Collision2D collision) => Note(ref counts.enters);
		public override void OnCollisionExit2D(Collision2D collision) => Note(ref counts.exits);
	}

	static GameObject Add(Scene scene, StringView name, Vector2 at, PhysicsMotion motion, Vector2 half)
	{
		let object = scene.CreateGameObject(name);
		object.Transform.Position = .(at.x, at.y, 0);
		if (s3D)
		{
			if (name == "Player")
				object.AddComponent<SphereCollider>().radius = 0.45f;
			else
				object.AddComponent<BoxCollider>().size = .(half.x * 2, half.y * 2, motion == .Static ? 4 : 0.8f);
			if (motion != .Static)
			{
				var rigid = object.AddComponent<Rigidbody>();
				rigid.isKinematic = motion == .Kinematic;
				rigid.freezeRotation = name == "Player";
			}
			return object;
		}
		object.AddComponent<Rigidbody2D>().bodyType = motion;
		object.AddComponent<Collider2D>().halfExtents = half;
		return object;
	}

	static void Build(Scene scene, bool lockstep)
	{
		Add(scene, "Ground", .(0, -0.5f), .Static, .(20, 0.5f));
		Add(scene, "Left", .(-8, 3), .Static, .(0.5f, 3));
		Add(scene, "Right", .(12, 3), .Static, .(0.5f, 3));
		scene.CreateGameObject("SpawnPoint").Transform.Position = .(-5, 1, 0);
		for (int32 i < Crates)
			Add(scene, scope $"Crate{i}", .(4 + (i % 2) * 0.9f, 0.4f + (i / 2) * 0.8f), .Dynamic, .(0.4f, 0.4f));
		let post = Add(scene, "Post", .(8.5f, 4), .Static, .(0.1f, 0.1f));
		let bob = Add(scene, "Bob", .(10, 4), .Dynamic, .(0.2f, 0.2f));
		if (s3D)
			bob.GetComponent<Rigidbody>().isKinematic = true;
		else
		{
			var hinge = bob.AddComponent<Joint2D>();
			hinge.connectedTo = post.GetComponent<Rigidbody2D>();
			hinge.anchor = .(-1.5f, 0);
		}
		// A shared object only the server's scripts touch, and a map whose tiles change.
		let lamp = scene.CreateGameObject("Lamp");
		lamp.Transform.Position = .(0, 6, 0);
		lamp.AddComponent<NetworkIdentity>();
		lamp.AddComponent<SpriteRenderer>();
		lamp.AddComponent<Light2D>();
		lamp.AddComponent<Animator2D>().clips = "idle.tanim2d;walk.tanim2d";
		let map = scene.CreateGameObject("Map");
		map.Transform.Position = .(0, 20, 0);
		map.AddComponent<Tilemap>();
		// In lockstep, as in 3D, what only the server's scripts move is best kept away from what everyone simulates.
		Add(scene, "Lift", .(lockstep ? -30 : -6.5f, 1), .Kinematic, .(0.7f, 0.1f)).AddComponent<NetworkIdentity>();
	}

	static GameObject MakePlayer(Scene scene)
	{
		let object = Add(scene, "Player", .(0, 2), .Dynamic, .(0.4f, 0.4f));
		if (!s3D)
		{
			object.GetComponent<Rigidbody2D>().freezeRotation = true;
			var collider = object.GetComponent<Collider2D>();
			collider.shape = .Circle;
			collider.radius = 0.45f;
			collider.friction = 0;
		}
		object.AddComponent<SpriteRenderer>();
		var animator = object.AddComponent<Animator2D>();
		animator.clips = "idle.tanim2d;walk.tanim2d;attack.tanim2d;sneak.tanim2d";
		animator.controller = "hero.tcontroller";
		animator.update = .Fixed;
		object.AddComponent<Runner>();
		return object;
	}

	static NetworkManager Join(Scene scene, bool lockstep)
	{
		Build(scene, lockstep);
		let network = new NetworkManager(scene);
		scene.Network = network;
		network.PlayerPrefab.Set("Net2DTest.Player");
		network.Lockstep = lockstep;
		return network;
	}

	static GameObject Player(NetworkManager network, int32 client)
	{
		for (let identity in network.IdentityStates)
			if (identity.ownerId == client && identity.PrefabName == "Net2DTest.Player")
				return identity.GameObject;
		return null;
	}

	/// What a machine's players and lamp look like, and its changed tiles.
	static void Looks(NetworkManager network, String text)
	{
		for (int32 id < 3)
		{
			let player = Player(network, id);
			if (player == null)
				continue;
			let sprite = player.GetComponent<SpriteRenderer>();
			let animator = player.GetComponent<Animator2D>();
			text.AppendF("p{} {} {:F2} {} {}; ", id, sprite.flipX, sprite.color.g, animator.CurrentState, animator.GetFloat("speed"));
		}
		let lamp = network.Scene.Find("Lamp");
		let light = lamp.GetComponent<Light2D>();
		text.AppendF("lamp {} {:F1} {:F1} {} {}; ", lamp.GetComponent<SpriteRenderer>().sortingOrder, light.intensity, light.color.r,
			lamp.GetComponent<Animator2D>().CurrentClip, lamp.Transform.LocalScale.x);
		let map = network.Scene.Find("Map").GetComponent<Tilemap>();
		text.AppendF("tiles {} {} {}", map.GetTile(0, 1, 1), map.GetTile(0, 2, 1), map.GetTile(0, 3, 1));
	}

	/// Where everything was at one tick of a client's, on it or on the server when it ran that tick's controls.
	typealias Places = List<(uint32 id, Vector3 position)>;
	const int Kept = 64;
	static void Note(NetworkManager network, Places places)
	{
		places.Clear();
		for (let identity in network.IdentityStates)
			if (identity.Body.IsValid)
				places.Add((identity.NetId, identity.Transform.Position));
	}

	static void Play(StringView provider, bool lockstep, uint16 port)
	{
		sWhat.Set(scope $"{provider}{(lockstep ? " lockstep" : "")}");
		sStop = false;
		if (!s3D)
			PhysicsBackends.Override2D(provider);
		Scene[3] scenes = .(scope .(), scope .(), scope .());
		NetworkManager[3] nets = ?;
		for (int i < 3)
			nets[i] = Join(scenes[i], lockstep);
		for (let scene in scenes)
			scene.StartPlay();
		defer
		{
			for (let scene in scenes)
			{
				scene.Network.Stop();
				scene.StopPlay();
			}
		}
		if (!nets[0].StartServer(port, true) || !nets[1].StartClient("127.0.0.1", port))
		{
			Check(false, "the session starts");
			return;
		}
		Check(!lockstep || nets[0].Lockstep, "lockstep is accepted");

		Places[3][Kept] here = default, there = default;
		uint32[3] acked = default;
		for (int i < 3)
			for (int k < Kept)
			{
				here[i][k] = new .();
				there[i][k] = new .();
			}
		defer
		{
			for (int i < 3)
				for (int k < Kept)
				{
					delete here[i][k];
					delete there[i][k];
				}
		}
		var worstJoint = 0.0f;
		int32 answered = 0, asked = 0;
		bool[3] turning = default;
		for (int32 tick < PlayTicks + SettleTicks)
		{
			if (tick == 200)
				nets[2].StartClient("127.0.0.1", port); // Joins late, with the crates already knocked about.
			sStop = tick >= PlayTicks;
			let lift = scenes[0].Find("Lift").Transform;
			if (!sStop)
				lift.Position = .(lift.Position.x, 1 + Math.Sin(tick * 0.03f) * 0.6f, 0);
			if (tick == 150)
			{
				// The server's scripts change how things look, and some tiles, before the last player joins...
				let lamp = scenes[0].Find("Lamp");
				lamp.GetComponent<SpriteRenderer>().sortingOrder = 7;
				var light = lamp.GetComponent<Light2D>();
				light.intensity = 3;
				light.color = .(0.5f, 1, 1, 1);
				lamp.GetComponent<Animator2D>().Play("walk");
				lamp.Transform.LocalScale = .(-1, 1, 1);
				let map = scenes[0].Find("Map").GetComponent<Tilemap>();
				Check(map.SetTile(0, 1, 1, "ground.ttileset", 1) && map.SetTile(0, 2, 1, "ground.ttileset", 3), "tiles are set");
			}
			if (tick == 400)
			{
				// ...and after, with a client asking for one tile more.
				scenes[0].Find("Map").GetComponent<Tilemap>().ClearTile(0, 2, 1);
				Scene.Active = scenes[1];
				scenes[1].Find("Map").GetComponent<Tilemap>().SetTile(0, 3, 1, "ground.ttileset", 1);
				if (let player = Player(nets[0], nets[1].LocalClientId))
					player.GetComponent<SpriteRenderer>().color = .(1, 0.25f, 0.25f, 1);
			}
			for (int i < 3)
			{
				let scene = scenes[i];
				let mine = i > 0 ? Player(nets[i], nets[i].LocalClientId) : null;
				let before = mine != null ? NetBody(mine).State.linearVelocity.x : 0;
				scene.FixedUpdate();
				scene.Update();
				let bob = scene.Find("Bob").Transform;
				let arm = bob.LocalToWorld.TransformPoint(.(-1.5f, 0, 0)) - scene.Find("Post").Transform.Position;
				worstJoint = Math.Max(worstJoint, arm.Length);
				if (mine != null && mine.GetComponent<Runner>() != null && !sStop && tick > 400)
				{
					// Turned round this tick: the body already goes the new way (unless something is in it).
					let wanted = nets[i].[Friend]mInputs[nets[i].[Friend]mTick % NetworkManager.[Friend]InputHistory].moveX;
					// Once a turn: one that is stopped by a body goes on being asked for, every tick.
					let turn = wanted * before < -1;
					if (turn && !turning[i])
					{
						asked++;
						if (NetBody(mine).State.linearVelocity.x * wanted > -0.5f)
							answered++;
					}
					turning[i] = turn;
				}
			}
			for (int i = 1; i < 3; i++)
			{
				if (nets[i].LocalClientId > 0)
					Note(nets[i], here[i][nets[i].Tick % Kept]);
				for (let client in nets[0].[Friend]mClients)
				{
					if (client.id != nets[i].LocalClientId || client.lastProcessedTick == acked[i])
						continue;
					acked[i] = client.lastProcessedTick;
					Note(nets[0], there[i][acked[i] % Kept]);
				}
			}
			SDL.SDL_DelayNS(2500000);
		}

		Check(nets[1].IsConnected && nets[2].IsConnected, "both clients stay connected");
		// A turn into a body it is pressed against can be stopped by it.
		Check(asked > 2 && answered * 5 >= asked * 4, scope $"a client's own player answers the same tick ({answered}/{asked})");
		Check(worstJoint < 0.1f, scope $"the hinge holds on every machine (worst {worstJoint:F3} m)");
		let limit = lockstep ? 0.0f : 0.05f; // Lockstep is exact.
		for (int i = 1; i < 3; i++)
		{
			float worst = 0;
			int32 compared = 0;
			let name = scope String();
			// The same tick on both: a client runs ahead of the server.
			for (let theirs in there[i][acked[i] % Kept])
			{
				for (let ours in here[i][acked[i] % Kept])
				{
					// What the server's scripts move is shown, not simulated: compared in 2D without lockstep only.
					if (ours.id != theirs.id || ((lockstep || s3D) && nets[0].FindIdentity(ours.id).GameObject.Name == "Lift"))
						continue;
					compared++;
					let apart = (ours.position - theirs.position).Length;
					if (apart > worst)
					{
						worst = apart;
						name.Set(nets[0].FindIdentity(theirs.id).GameObject.Name);
					}
				}
			}
			let expected = Looks(nets[0], .. scope .()), seen = Looks(nets[i], .. scope .());
			Check(seen == expected && seen.Contains("0.25") && seen.Contains("lamp 7 3.0 0.5 walk -1; tiles 1 0 1"),
				scope $"client {i} looks the same ({seen}){(seen == expected ? "" : scope:: $" as the server ({expected})")}");
			Check(compared == Crates + 3 + (s3D ? 0 : lockstep ? 1 : 2) && worst <= limit, scope $"client {i} agrees with the server ({compared} bodies, worst {worst:F4} m {name})");
			Check(nets[i].PredictedBodies >= Crates, scope $"client {i} runs the loose bodies itself ({nets[i].PredictedBodies})");
			let runner = Player(nets[i], nets[i].LocalClientId).GetComponent<Runner>().counts;
			Check(runner.enters > 5 && Math.Abs(runner.enters - runner.exits) <= 4 && runner.fromReplay == 0,
				scope $"client {i} contacts pair up ({runner.enters} in, {runner.exits} out, {runner.fromReplay} while replaying)");
			Console.WriteLine(scope $"net2d {sWhat}: client {i} rollbacks {nets[i].Rollbacks}, own {nets[i].CorrectionsOwn}, bodies {nets[i].CorrectionsBodies}, replayed {nets[i].ReplayedTicks} ticks at {(double)nets[i].RollbackNanoseconds / Math.Max(nets[i].ReplayedTicks, 1) / 1000:F0} us");
			if (lockstep)
				Check(nets[i].LockstepStatesTaken > 0 && nets[i].HashChecks > 10 && nets[i].HashMismatches == 0,
					scope $"client {i} hashes match ({nets[i].HashChecks} checked, {nets[i].HashMismatches} differ, {nets[i].LockstepStatesTaken} states taken, {nets[i].LockstepReplays} replays)");
		}
	}

	/// `only`: one of the cases (Stampede2D, the same in lockstep, Rapier2D, the same in lockstep); 3D in both ways after them; -1 runs them all.
	public static int Run(int32 only = -1)
	{
		let folder = Path.GetTempPath(.. scope .());
		folder.AppendF("tallow-net2d-{}-{}", only, DateTime.UtcNow.Ticks);
		Directory.CreateDirectory(folder).IgnoreError();
		let project = scope String(Assets.ProjectPath);
		Assets.ProjectPath.Set(folder);
		Animator2DTest.[Friend]sFolder = folder;
		TilemapTest.[Friend]sFolder = folder;
		sWhat.Set("setup");
		SpriteAssets.Invalidate();
		Check(Animator2DTest.[Friend]WriteInputs() && TilemapTest.[Friend]WriteInputs(), "write clips and tiles");
		defer
		{
			Assets.ProjectPath.Set(project);
			SpriteAssets.Invalidate();
			for (let entry in Directory.EnumerateFiles(folder))
				File.Delete(entry.GetFilePath(.. scope .())).IgnoreError();
			Directory.Delete(folder).IgnoreError();
		}
		int32 at = 0;
		NetworkManager.RegisterPrefab("Net2DTest.Player", new => MakePlayer);
		NetworkManager.SimulatedLagMs = 10;
		NetworkManager.SimulatedJitterMs = 6;
		NetworkManager.SimulatedLossPercent = 3;
		const uint16 port = 47831;
		for (let id in StringView[?]("Stampede2D", "Rapier2D", "3D"))
		{
			s3D = id == "3D";
			let provider = PhysicsBackends.Find(id, .Two);
			if (!s3D && (provider == null || !provider.Available))
			{
				Console.WriteLine(scope $"net2d: {id} is not linked here, skipped");
				at += 2;
				continue;
			}
			for (let lockstep in bool[?](false, true))
			{
				if (only < 0 || only == at)
					Play(id, lockstep, port + (uint16)at);
				at++;
			}
		}
		Console.WriteLine(sFailed == 0 ? "NET2D TEST PASS" : scope $"NET2D TEST FAIL ({sFailed})");
		return sFailed == 0 ? 0 : 1;
	}
}
