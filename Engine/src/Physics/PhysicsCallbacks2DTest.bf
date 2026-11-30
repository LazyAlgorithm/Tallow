using System;
using System.Collections;

namespace Tallow;

/// D3c gameplay callback dispatch. Runs the real scene tick, so the callbacks come
/// through the installed Contacts2D ordering, destruction checks and enabled rules.
static class PhysicsCallbacks2DTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D3c callbacks: {what}"); }
	}

	public enum CallbackKind : int32
	{
		CollisionEnter, CollisionStay, CollisionExit, TriggerEnter, TriggerStay, TriggerExit,
		CollisionEnter2D, CollisionStay2D, CollisionExit2D, TriggerEnter2D, TriggerStay2D, TriggerExit2D
	}

	public struct CallbackRecord
	{
		public CallbackKind kind;
		public int32 tick;
		public GameObject self, other;
		public Vector2 point, normal;
		public float value;
	}

	public static List<CallbackRecord> sLog = new List<CallbackRecord>() ~ delete _;
	public static int32 sTick;

	public static void Reset()
	{
		sLog.Clear();
		sTick = 0;
	}

	public static void Log(CallbackKind kind, Component self, GameObject other) => Log(kind, self, other, .Zero, .Zero, 0);

	public static void Log(CallbackKind kind, Component self, GameObject other, Vector2 point, Vector2 normal, float value)
	{
		sLog.Add(.() { kind = kind, tick = sTick, self = self?.GameObject, other = other, point = point, normal = normal, value = value });
	}

	[Component]
	public class Probe2D : Component
	{
		public int32 collisionEnter, collisionStay, collisionExit;
		public int32 triggerEnter, triggerStay, triggerExit;
		public int32 collisionEnter3D, collisionStay3D, collisionExit3D;
		public bool destroyOtherOnEnter2D;

		public override void OnCollisionEnter2D(Collision2D collision)
		{
			collisionEnter++;
			PhysicsCallbacks2DTest.Log(.CollisionEnter2D, this, collision.gameObject, collision.point, collision.normal, collision.impulse);
			if (destroyOtherOnEnter2D && collision.gameObject != null)
			{
				destroyOtherOnEnter2D = false;
				collision.gameObject.Scene.Destroy(collision.gameObject);
			}
		}
		public override void OnCollisionStay2D(Collision2D collision)
		{
			collisionStay++;
			PhysicsCallbacks2DTest.Log(.CollisionStay2D, this, collision.gameObject, collision.point, collision.normal, collision.impulse);
		}
		public override void OnCollisionExit2D(Collision2D collision)
		{
			collisionExit++;
			PhysicsCallbacks2DTest.Log(.CollisionExit2D, this, collision.gameObject, collision.point, collision.normal, collision.impulse);
		}
		public override void OnTriggerEnter2D(GameObject other) { triggerEnter++; PhysicsCallbacks2DTest.Log(.TriggerEnter2D, this, other); }
		public override void OnTriggerStay2D(GameObject other) { triggerStay++; PhysicsCallbacks2DTest.Log(.TriggerStay2D, this, other); }
		public override void OnTriggerExit2D(GameObject other) { triggerExit++; PhysicsCallbacks2DTest.Log(.TriggerExit2D, this, other); }
		public override void OnCollisionEnter(Collision collision)
		{
			collisionEnter3D++;
			PhysicsCallbacks2DTest.Log(.CollisionEnter, this, collision.gameObject,
				.(collision.point.x, collision.point.y), .(collision.normal.x, collision.normal.y), collision.relativeSpeed);
		}
		public override void OnCollisionStay(Collision collision) { collisionStay3D++; PhysicsCallbacks2DTest.Log(.CollisionStay, this, collision.gameObject); }
		public override void OnCollisionExit(Collision collision) { collisionExit3D++; PhysicsCallbacks2DTest.Log(.CollisionExit, this, collision.gameObject); }
	}

	static void Tick(Scene scene)
	{
		sTick++;
		scene.FixedUpdate();
	}

	static GameObject Body2D(Scene scene, StringView name, Vector2 position, PhysicsMotion motion,
		Vector2 halfExtents, PhysicsShape2D shape = .Box, float radius = 0.25f, bool sensor = false)
	{
		let obj = scene.CreateGameObject(name);
		obj.Transform.Position = .(position.x, position.y, 0);
		let body = obj.AddComponent<Rigidbody2D>();
		body.bodyType = motion;
		body.allowSleeping = false;
		let collider = obj.AddComponent<Collider2D>();
		collider.shape = shape;
		collider.halfExtents = halfExtents;
		collider.radius = radius;
		collider.isTrigger = sensor;
		return obj;
	}

	static GameObject ColliderOnly2D(Scene scene, StringView name, Vector2 position, Vector2 halfExtents)
	{
		let obj = scene.CreateGameObject(name);
		obj.Transform.Position = .(position.x, position.y, 0);
		obj.AddComponent<Collider2D>().halfExtents = halfExtents;
		return obj;
	}

	static GameObject Body3D(Scene scene, StringView name, Vector3 position, bool kinematic, Vector3 size)
	{
		let obj = scene.CreateGameObject(name);
		obj.Transform.Position = position;
		let body = obj.AddComponent<Rigidbody>();
		body.isKinematic = kinematic;
		body.useGravity = !kinematic;
		body.allowSleeping = false;
		body.freezeRotation = true;
		obj.AddComponent<BoxCollider>().size = size;
		return obj;
	}

	static int32 First(CallbackKind kind)
	{
		for (int32 i = 0; i < sLog.Count; i++)
			if (sLog[i].kind == kind) return i;
		return -1;
	}

	/// All 3D dispatch precedes 2D dispatch inside one tick.
	static bool MixedTick()
	{
		bool sawMixed = false;
		int32 i = 0;
		while (i < sLog.Count)
		{
			let tick = sLog[i].tick;
			int32 first3 = -1, last3 = -1, first2 = -1;
			while (i < sLog.Count && sLog[i].tick == tick)
			{
				if ((int32)sLog[i].kind <= (int32)CallbackKind.TriggerExit)
				{
					if (first3 < 0) first3 = i;
					last3 = i;
				}
				else if (first2 < 0) first2 = i;
				i++;
			}
			if (first3 >= 0 && first2 >= 0)
			{
				sawMixed = true;
				if (last3 > first2) return false;
			}
		}
		return sawMixed;
	}

	/// A falling planar ball crosses a trigger, lands on a floor, and reports one
	/// enter/stay/exit per pair. A 3D pair in the same tick checks dimension order.
	static void ContactsAndTriggers()
	{
		let before = sFailed;
		Reset();
		let scene = scope Scene();
		let floor3D = Body3D(scene, "floor 3D", .(0,-0.5f,0), true, .(10,1,10));
		let box3D = Body3D(scene, "box 3D", .(0,0.4f,0), false, .(1,1,1));
		let floor = Body2D(scene, "floor 2D", .(20,-0.5f), .Static, .(4,0.5f));
		let resting = Body2D(scene, "resting 2D", .(20,0.4f), .Dynamic, .(0.5f,0.5f));
		let trigger = Body2D(scene, "trigger 2D", .(32,1.8f), .Static, .(3,0.2f), .Box, 0.25f, true);
		let faller = Body2D(scene, "faller 2D", .(32,3), .Dynamic, .(0.25f,0.25f), .Circle);
		Body2D(scene, "other floor 2D", .(32,-0.5f), .Static, .(4,0.5f));
		let probe3D = box3D.AddComponent<Probe2D>();
		let floor3DProbe = floor3D.AddComponent<Probe2D>();
		let restProbe = resting.AddComponent<Probe2D>();
		let floorProbe = floor.AddComponent<Probe2D>();
		let fallProbe = faller.AddComponent<Probe2D>();
		let triggerProbe = trigger.AddComponent<Probe2D>();
		scene.StartPlay();
		if (scene.Physics2D == null) { Check(false, "planar world"); return; }
		for (int i < 180) Tick(scene);
		Check(probe3D.collisionEnter3D == 1 && probe3D.collisionStay3D > 0 &&
			floor3DProbe.collisionEnter3D == 1 && probe3D.collisionEnter == 0 &&
			floor3DProbe.collisionEnter == 0, "3D pair enters once and reports to both sides only");
		Check(restProbe.collisionEnter == 1 && restProbe.collisionStay > 0 &&
			floorProbe.collisionEnter == 1 && floorProbe.collisionStay > 0 &&
			restProbe.collisionEnter3D == 0 && floorProbe.collisionEnter3D == 0,
			"2D pair enters once and reports to both sides only");
		Check(triggerProbe.triggerEnter == 1 && triggerProbe.triggerStay > 0 && triggerProbe.triggerExit == 1,
			"2D trigger enter/stay/exit once");
		Check(fallProbe.triggerEnter == 1 && fallProbe.triggerExit == 1 && fallProbe.collisionEnter == 1 &&
			fallProbe.collisionEnter3D == 0, "faller sees its planar trigger and floor only");
		let triggerIn = First(.TriggerEnter2D), triggerOut = First(.TriggerExit2D);
		int32 contactIn = -1;
		for (int32 i = 0; i < sLog.Count; i++)
			if (sLog[i].kind == .CollisionEnter2D && sLog[i].self == faller) { contactIn = i; break; }
		Check(triggerIn >= 0 && triggerOut > triggerIn && contactIn > triggerOut,
			"trigger enter -> exit -> floor contact order");
		// Normal points out of the other object, towards this one.
		for (let record in sLog)
		{
			if (record.kind == .CollisionEnter2D && record.self == resting)
				Check(record.normal.y > 0.9f, "2D normal out of the floor is up");
			if (record.kind == .CollisionEnter2D && record.self == floor)
				Check(record.normal.y < -0.9f, "2D normal out of the floor is down for the floor");
		}
		Check(MixedTick(), "3D dispatch precedes 2D dispatch in a mixed tick");
		Check(sLog.Count > 0 && sLog[sLog.Count-1].tick > 0, "callbacks run in fixed ticks");
		// Impulse is a finite nonnegative solver value.
		for (let record in sLog)
			if (record.kind == .CollisionStay2D)
				Check(record.value.IsFinite && record.value >= 0, "stay impulse finite and nonnegative");
		scene.StopPlay();
		Console.WriteLine(sFailed == before ? "D3c contacts-triggers RESULT PASS" : "D3c contacts-triggers RESULT FAIL");
	}

	/// A compound body reports one callback per body pair, not per collider.
	static void Compound()
	{
		let before = sFailed;
		Reset();
		let scene = scope Scene();
		let root = Body2D(scene, "compound root", .(50,0), .Static, .(2,0.5f));
		let left = ColliderOnly2D(scene, "compound left", .(46,0), .(2,0.5f));
		let right = ColliderOnly2D(scene, "compound right", .(54,0), .(2,0.5f));
		left.Transform.SetParent(root.Transform, true);
		right.Transform.SetParent(root.Transform, true);
		let ball = Body2D(scene, "compound ball", .(46,3), .Dynamic, .(0.25f,0.25f), .Circle);
		let rootProbe = root.AddComponent<Probe2D>();
		let ballProbe = ball.AddComponent<Probe2D>();
		scene.StartPlay();
		if (scene.Physics2D == null) { Check(false, "planar world"); return; }
		for (int i < 120) Tick(scene);
		let owned = scene.World.Get<PhysicsOwnedBody2D>(root.Entity);
		Check(owned != null && scene.Physics2D.ColliderCount(owned.reference.body) == 3,
			"compound root owns three colliders");
		Check(ballProbe.collisionEnter == 1 && ballProbe.collisionStay > 0 && rootProbe.collisionEnter == 1,
			"one enter per body pair across compound colliders");
		scene.StopPlay();
		Console.WriteLine(sFailed == before ? "D3c compound RESULT PASS" : "D3c compound RESULT FAIL");
	}

	/// A disabled component or inactive object receives nothing; re-enabling during
	/// contact resumes with Stay, never a duplicate Enter.
	static void EnabledAndInactive()
	{
		let before = sFailed;
		Reset();
		let scene = scope Scene();
		let floor = Body2D(scene, "enabled floor", .(60,-0.5f), .Static, .(10,0.5f));
		let ball = Body2D(scene, "enabled ball", .(60,3), .Dynamic, .(0.25f,0.25f), .Circle);
		let ballProbe = ball.AddComponent<Probe2D>();
		let floorProbe = floor.AddComponent<Probe2D>();
		ballProbe.Enabled = false;
		scene.StartPlay();
		if (scene.Physics2D == null) { Check(false, "planar world"); return; }
		for (int i < 120) Tick(scene);
		Check(ballProbe.collisionEnter == 0 && ballProbe.collisionStay == 0 && floorProbe.collisionEnter == 1,
			"disabled component receives nothing while the pair enters");
		ballProbe.Enabled = true;
		for (int i < 10) Tick(scene);
		Check(ballProbe.collisionEnter == 0 && ballProbe.collisionStay > 0,
			"re-enabling during contact resumes with Stay");
		ball.SetActive(false);
		let inactiveEnter = ballProbe.collisionEnter, inactiveStay = ballProbe.collisionStay, inactiveExit = ballProbe.collisionExit;
		for (int i < 10) Tick(scene);
		Check(ballProbe.collisionEnter == inactiveEnter && ballProbe.collisionStay == inactiveStay &&
			ballProbe.collisionExit == inactiveExit, "inactive object receives nothing");
		ball.SetActive(true);
		scene.StopPlay();
		Console.WriteLine(sFailed == before ? "D3c enabled-inactive RESULT PASS" : "D3c enabled-inactive RESULT FAIL");
	}

	/// Destroying the other object inside a callback stops its callbacks without
	/// breaking the tick; the survivor later sees an exit with no object.
	static void Destruction()
	{
		let before = sFailed;
		Reset();
		let scene = scope Scene();
		let floor = Body2D(scene, "destroy floor", .(70,-0.5f), .Static, .(10,0.5f));
		let ball = Body2D(scene, "destroy ball", .(70,3), .Dynamic, .(0.25f,0.25f), .Circle);
		let floorProbe = floor.AddComponent<Probe2D>();
		let ballProbe = ball.AddComponent<Probe2D>();
		floorProbe.destroyOtherOnEnter2D = true;
		scene.StartPlay();
		if (scene.Physics2D == null) { Check(false, "planar world"); return; }
		for (int i < 120) Tick(scene);
		Check(floorProbe.collisionEnter == 1 && ball.IsDestroyed, "enter callback destroyed the other object");
		Check(ballProbe.collisionEnter <= 1 && ballProbe.collisionStay == 0,
			"destroyed object gets no further callbacks");
		Check(floorProbe.collisionExit >= 1, "survivor is told the pair ended");
		for (int i < 10) Tick(scene);
		Check(true, "ticks continue after destruction");
		scene.StopPlay();
		Console.WriteLine(sFailed == before ? "D3c destruction RESULT PASS" : "D3c destruction RESULT FAIL");
	}

	/// Play/stop/play recreates the world without replaying the previous run's pairs.
	static void Reload()
	{
		let before = sFailed;
		Reset();
		let scene = scope Scene();
		Body2D(scene, "reload floor", .(80,-0.5f), .Static, .(10,0.5f));
		let ball = Body2D(scene, "reload ball", .(80,3), .Dynamic, .(0.25f,0.25f), .Circle);
		let probe = ball.AddComponent<Probe2D>();
		scene.StartPlay();
		if (scene.Physics2D == null) { Check(false, "planar world"); return; }
		for (int i < 120) Tick(scene);
		Check(probe.collisionEnter == 1, "first run enters once");
		scene.StopPlay();
		let stopped = probe.collisionEnter;
		scene.FixedUpdate();
		Check(probe.collisionEnter == stopped, "no callbacks while stopped");
		probe.collisionEnter = probe.collisionStay = probe.collisionExit = 0;
		sLog.Clear();
		scene.StartPlay();
		Check(scene.Physics2D != null, "reload creates a fresh planar world");
		for (int i < 120) Tick(scene);
		Check(probe.collisionEnter == 1 && probe.collisionExit == 0, "reload enters exactly once, no replayed exit");
		scene.StopPlay();
		Console.WriteLine(sFailed == before ? "D3c reload RESULT PASS" : "D3c reload RESULT FAIL");
	}

	/// An instantiated prefab's planar bodies report through the same dispatch.
	static void PrefabInstance()
	{
		let before = sFailed;
		Reset();
		let source = scope Scene();
		let prefabFloor = Body2D(source, "prefab floor", .(90,-0.5f), .Static, .(10,0.5f));
		let text = scope String();
		SceneSerializer.SaveObjectTree(prefabFloor, text);
		Check(text.Contains("Tallow.Rigidbody2D") && text.Contains("Tallow.Collider2D"), "prefab text carries planar components");
		let scene = scope Scene();
		let instance = SceneSerializer.Instantiate(scene, text);
		Check(instance != null, "prefab instantiates");
		if (instance == null) { Console.WriteLine("D3c prefab RESULT FAIL"); return; }
		let ball = Body2D(scene, "prefab ball", .(90,3), .Dynamic, .(0.25f,0.25f), .Circle);
		let probe = ball.AddComponent<Probe2D>();
		let instanceProbe = instance.AddComponent<Probe2D>();
		scene.StartPlay();
		if (scene.Physics2D == null) { Check(false, "planar world"); return; }
		for (int i < 120) Tick(scene);
		Check(probe.collisionEnter == 1 && instanceProbe.collisionEnter == 1,
			"prefab instance and scene body report one pair");
		bool otherIsInstance = false;
		for (let record in sLog)
			if (record.kind == .CollisionEnter2D && record.self == ball && record.other == instance) otherIsInstance = true;
		Check(otherIsInstance, "callback names the prefab instance");
		scene.StopPlay();
		Console.WriteLine(sFailed == before ? "D3c prefab RESULT PASS" : "D3c prefab RESULT FAIL");
	}

	/// One script family sees only its dimension's peer; the mixed object sees both.
	static void MixedDimensions()
	{
		let before = sFailed;
		Reset();
		let scene = scope Scene();
		let mixed = scene.CreateGameObject("mixed body");
		mixed.Transform.Position = .(100,0,0);
		let mixed3D = mixed.AddComponent<Rigidbody>(); mixed3D.isKinematic = true; mixed3D.useGravity = false;
		mixed.AddComponent<BoxCollider>().size = .(2,1,2);
		let mixed2D = mixed.AddComponent<Rigidbody2D>(); mixed2D.bodyType = .Static;
		mixed.AddComponent<Collider2D>().halfExtents = .(1,0.5f);
		let mixedProbe = mixed.AddComponent<Probe2D>();
		let peer3D = Body3D(scene, "peer 3D", .(100,4,0), false, .(1,1,1));
		let peer2D = Body2D(scene, "peer 2D", .(100,4), .Dynamic, .(0.25f,0.25f), .Circle);
		let probe3D = peer3D.AddComponent<Probe2D>();
		let probe2D = peer2D.AddComponent<Probe2D>();
		scene.StartPlay();
		if (scene.Physics2D == null) { Check(false, "planar world"); return; }
		for (int i < 180) Tick(scene);
		Check(probe3D.collisionEnter3D == 1 && probe3D.collisionEnter == 0,
			"3D peer gets only 3D callbacks");
		Check(probe2D.collisionEnter == 1 && probe2D.collisionEnter3D == 0,
			"2D peer gets only 2D callbacks");
		Check(mixedProbe.collisionEnter3D == 1 && mixedProbe.collisionEnter == 1,
			"one script on a mixed object handles both families");
		scene.StopPlay();
		Console.WriteLine(sFailed == before ? "D3c mixed RESULT PASS" : "D3c mixed RESULT FAIL");
	}

	public static int Run()
	{
		sFailed = 0;
		ContactsAndTriggers();
		Compound();
		EnabledAndInactive();
		Destruction();
		Reload();
		PrefabInstance();
		MixedDimensions();
		Console.WriteLine(sFailed == 0 ? "D3c RESULT PASS" : scope $"D3c RESULT FAIL ({sFailed})");
		return sFailed == 0 ? 0 : 1;
	}
}
