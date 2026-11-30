using System;
using System.IO;

namespace Tallow;

/// D5g gate: the playable 2D fixture (falling sprite, ground collider, a script receiving a planar
/// callback) survives save and reopen, and the reopened scene plays bit-identically to the authored
/// one. A mixed 2D/3D entity round-trips through a prefab file and a scene save, and its instance
/// stops a falling sprite through the same callback.
static class PlayableFixture2DTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D5g playable fixture: {what}"); }
	}

	static int32 sTick;

	/// The fixture's gameplay script: records the first planar collision it is told about.
	[Component]
	public class FixtureProbe2D : Component
	{
		public int32 enters;
		public int32 firstTick = -1;
		public GameObject other;

		public override void OnCollisionEnter2D(Collision2D collision)
		{
			if (enters++ == 0) { firstTick = sTick; other = collision.gameObject; }
		}
	}

	struct Outcome
	{
		public int32 enters, firstTick;
		public String other;
		public Vector3 position;
	}

	static GameObject Sprite2D(Scene scene, StringView name, Vector2 position, Vector2 size, PhysicsMotion motion)
	{
		let obj = scene.CreateGameObject(name);
		obj.Transform.Position = .(position.x, position.y, 0);
		obj.AddComponent<SpriteRenderer>().size = size;
		obj.AddComponent<Rigidbody2D>().bodyType = motion;
		obj.AddComponent<Collider2D>().halfExtents = size * 0.5f;
		return obj;
	}

	/// The same content as tests/fixtures/2d-suite-baseline/src/Scenes/Playable2D.tscene.
	static void Build(Scene scene)
	{
		let camera = scene.CreateGameObject("Camera");
		camera.Transform.Position = .(0, 0, -10);
		let view = camera.AddComponent<Camera>();
		view.orthographic = true; view.orthographicSize = 4;
		Sprite2D(scene, "Ground", .(0, -3), .(8, 0.6f), .Static);
		let falling = Sprite2D(scene, "Falling Sprite", .(-1, 2), .(1, 1), .Dynamic);
		falling.AddComponent<FixtureProbe2D>();
	}

	/// One object carrying both dimensions' renderers and colliders, with a sprite child.
	static GameObject Mixed(Scene scene)
	{
		let sign = scene.CreateGameObject("Mixed Sign");
		sign.Transform.Position = .(3, -2, 0);
		sign.AddComponent<MeshRenderer>();
		sign.AddComponent<BoxCollider>().size = .(2, 0.5f, 1);
		sign.AddComponent<SpriteRenderer>().size = .(2, 0.5f);
		sign.AddComponent<Rigidbody2D>().bodyType = .Static;
		let collider = sign.AddComponent<Collider2D>();
		collider.halfExtents = .(1, 0.25f);
		collider.membership = 4;
		let label = scene.CreateGameObject("Label");
		label.Transform.SetParent(sign.Transform, false);
		label.Transform.LocalPosition = .(0, 0.5f, 0);
		label.AddComponent<SpriteRenderer>().size = .(1, 0.25f);
		return sign;
	}

	static bool IsMixed(GameObject sign)
	{
		if (sign == null) return false;
		let collider = sign.GetComponent<Collider2D>();
		let sprite = sign.GetComponent<SpriteRenderer>();
		let boxCollider = sign.GetComponent<BoxCollider>();
		let body = sign.GetComponent<Rigidbody2D>();
		let label = sign.Transform.Children.Count == 1 ? sign.Transform.Children[0].GameObject : null;
		return sign.HasComponent<MeshRenderer>() && boxCollider != null && boxCollider.size == Vector3(2, 0.5f, 1) &&
			sprite && sprite.size == Vector2(2, 0.5f) && body && body.bodyType == .Static &&
			collider && collider.halfExtents == Vector2(1, 0.25f) && collider.membership == 4 &&
			label != null && label.Name == "Label" && label.GetComponent<SpriteRenderer>() &&
			label.Transform.LocalPosition == Vector3(0, 0.5f, 0);
	}

	static Outcome Play(Scene scene, StringView probeName, String otherName, int ticks = 240)
	{
		Outcome outcome = default;
		outcome.other = otherName;
		// The editor's Play: snapshot the scene, play, then restore the snapshot on Stop.
		let snapshot = scope String();
		SceneSerializer.Save(scene, snapshot);
		scene.StartPlay();
		Check(scene.Physics2D != null, "play creates the planar world");
		sTick = 0;
		for (int i < ticks) { sTick++; scene.FixedUpdate(); }
		let obj = scene.Find(probeName);
		let probe = obj?.GetComponent<FixtureProbe2D>();
		if (probe != null)
		{
			outcome.enters = probe.enters;
			outcome.firstTick = probe.firstTick;
			if (probe.other != null) otherName.Set(probe.other.Name);
			outcome.position = obj.Transform.Position;
		}
		scene.StopPlay();
		Check(SceneSerializer.Load(scene, snapshot), "stop restores the play snapshot");
		return outcome;
	}

	static bool Same(Outcome a, Outcome b) =>
		a.enters == b.enters && a.firstTick == b.firstTick && a.other == b.other &&
		Bits(a.position.x) == Bits(b.position.x) && Bits(a.position.y) == Bits(b.position.y) && Bits(a.position.z) == Bits(b.position.z);

	static uint32 Bits(float value) { var v = value; return *(uint32*)&v; }

	static void SaveReopenPlay()
	{
		let before = sFailed;
		let authored = scope Scene();
		Build(authored);
		let text = scope String();
		SceneSerializer.Save(authored, text);
		Check(text.Contains("Tallow.SpriteRenderer") && text.Contains("Tallow.Rigidbody2D") &&
			text.Contains("Tallow.Collider2D") && text.Contains("FixtureProbe2D"), "saved fixture carries sprite, body, collider and script");

		let path = scope String(); path.AppendF("{}tallow-d5g-fixture.tscene", Path.GetTempPath(.. scope .()));
		defer File.Delete(path);
		Check(File.WriteAllText(path, text) case .Ok, "write the fixture to disk");
		let fromDisk = scope String();
		Check(File.ReadAllText(path, fromDisk) case .Ok, "read the fixture back");
		let reopened = scope Scene();
		Check(SceneSerializer.Load(reopened, fromDisk), "reopen the saved fixture");
		let again = scope String();
		SceneSerializer.Save(reopened, again);
		Check(again == text, "reopened fixture saves to identical text");
		let falling = reopened.Find("Falling Sprite");
		Check(falling != null && falling.GetComponent<SpriteRenderer>() && falling.GetComponent<Rigidbody2D>() &&
			falling.GetComponent<Collider2D>() && falling.GetComponent<FixtureProbe2D>() != null,
			"reopened falling sprite keeps every component");

		let authoredOther = scope String(), reopenedOther = scope String();
		let a = Play(authored, "Falling Sprite", authoredOther);
		let b = Play(reopened, "Falling Sprite", reopenedOther);
		Check(a.enters == 1 && a.firstTick > 0 && authoredOther == "Ground", "falling sprite lands on the ground once and the script is told");
		Check(Math.Abs(a.position.y - (-2.2f)) < 0.05f && a.position.z == 0, "falling sprite rests on the ground on z = 0");
		Check(Same(a, b), "authored and reopened fixtures play bit-identically");
		let replayOther = scope String();
		let c = Play(reopened, "Falling Sprite", replayOther);
		Check(Same(b, c), "stop restores the authored scene and a second play repeats exactly");
		let afterPlay = scope String();
		SceneSerializer.Save(reopened, afterPlay);
		Check(afterPlay == text, "play and stop leave the saved fixture unchanged");
		Console.WriteLine(scope $"D5g fixture enter={a.enters} tick={a.firstTick} other={authoredOther} y={a.position.y:F4}");
		Console.WriteLine(sFailed == before ? "D5g fixture save/reopen RESULT PASS" : "D5g fixture save/reopen RESULT FAIL");
	}

	static void MixedPrefab()
	{
		let before = sFailed;
		let source = scope Scene();
		let sign = Mixed(source);
		Check(IsMixed(sign), "mixed entity authored with both dimensions");
		let path = scope String(); path.AppendF("{}tallow-d5g-mixed.tprefab", Path.GetTempPath(.. scope .()));
		defer { File.Delete(path); Prefab.ClearCache(); }
		Check(Prefab.Save(sign, path), "save mixed prefab");

		let scene = scope Scene();
		Build(scene);
		let instance = Prefab.Create(scene, path);
		Check(IsMixed(instance), "prefab instance keeps 2D and 3D components, fields and child");
		if (instance == null) { Console.WriteLine("D5g mixed prefab RESULT FAIL"); return; }
		instance.Transform.Position = .(3, -2, 0);
		let dropper = Sprite2D(scene, "Dropper", .(3, 1), .(0.5f, 0.5f), .Dynamic);
		dropper.GetComponent<Collider2D>().mask = 4;
		dropper.AddComponent<FixtureProbe2D>();

		let text = scope String();
		SceneSerializer.Save(scene, text);
		let reopened = scope Scene();
		Check(SceneSerializer.Load(reopened, text), "reopen scene holding the mixed instance");
		Check(IsMixed(reopened.Find("Mixed Sign")), "mixed instance survives scene save and reopen");

		let otherA = scope String(), otherB = scope String();
		let a = Play(scene, "Dropper", otherA);
		let b = Play(reopened, "Dropper", otherB);
		Check(a.enters == 1 && otherA == "Mixed Sign", "falling sprite lands on the mixed instance's planar collider");
		Check(Math.Abs(a.position.y - (-1.5f)) < 0.05f, "falling sprite rests on the mixed instance");
		Check(Same(a, b), "mixed scene plays identically after reopen");
		Console.WriteLine(scope $"D5g mixed enter={a.enters} other={otherA} y={a.position.y:F4}");
		Check(IsMixed(reopened.Find("Mixed Sign")), "mixed instance is unchanged after play and stop");
		Console.WriteLine(sFailed == before ? "D5g mixed prefab RESULT PASS" : "D5g mixed prefab RESULT FAIL");
	}

	public static int Run()
	{
		sFailed = 0;
		SaveReopenPlay();
		MixedPrefab();
		Console.WriteLine(sFailed == 0 ? "D5g playable fixture RESULT PASS" : scope $"D5g playable fixture RESULT FAIL ({sFailed})");
		return sFailed == 0 ? 0 : 1;
	}
}
