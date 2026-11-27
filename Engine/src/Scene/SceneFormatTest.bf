using System;
using System.Collections;
using System.IO;

namespace Tallow;

/// D3b persistence prerequisite: real serialization/load paths, no pose-owner claim.
static class SceneFormatTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D3b scene format: {what}"); }
	}
	const StringView Legacy = "scene \"Format test\"\nenv exposure 2\nobject 41 parent 0 active 1 name \"Parent\"\ntransform 1 2 7 0 0 0 1 1 1 1\nobject 42 parent 41 active 1 name \"Child\"\ntransform 3 4 5 0 0 0 1 2 3 4\ncomponent Missing.FormatProbe enabled 1\nfield opaque \"keep this\"\n";

	static void Parser()
	{
		Check(SceneFormat.Read(Legacy, var legacy) == .None && legacy == 0, "unversioned defaults to zero");
		Check(SceneFormat.Read("\r\n\tformat\t1\t0\r\n", var current) == .None && current == 1, "CRLF and whitespace");
		for (let header in StringView[]("format", "format 1", "format 1 0 extra", "format -1 0", "format +1 0",
			"format 1 -1", "format 1 0.0", "format 1e0 0", "format 4294967296 0", "format 1 4294967296",
			"format \"1\" 0", "format 1 0\nformat 1 0"))
			Check(SceneFormat.Read(header, var ignored) == .InvalidHeader, "malformed/duplicate header refused");
		Check(SceneFormat.Read("format 2 0", var future) == .UnsupportedMajor, "future major refused");
		Check(SceneFormat.Read("\xEF\xBB\xBFformat 2 0", var bom) == .UnsupportedMajor, "BOM cannot hide a future header");
		Check(SceneFormat.Read("format 0 0", var zero) == .UnsupportedMajor, "explicit zero header is not defined");
		Check(SceneFormat.Read("format 1 1", var minor) == .UnsupportedMinor, "future additive minor refused until lossless editing exists");
		Check(SceneFormat.Read(scope $"{Legacy}format 2 0\n", var late) == .UnsupportedMajor,
			"entire document scanned before any objects can load");
		Check(SceneFormat.Read("field message \"format 2 0\"\n", var field) == .None && field == 0,
			"field contents are not mistaken for a header");
	}

	static void RoundTrip(StringView dir)
	{
		let scene = scope Scene();
		let loaded = scope Scene();
		Check(SceneSerializer.Load(scene, Legacy), "legacy scene load");
		let legacy = scope String(); SceneSerializer.Save(scene, legacy);
		Check(!legacy.StartsWith("format ") && SceneSerializer.Load(loaded, legacy) && loaded.SerializedFormat == 0,
			"untouched legacy save/reopen keeps schema zero");
		Check(SceneSerializer.Load(scene, scope $"format 1 0\n{Legacy}"), "schema one load");
		let saved = scope String(); SceneSerializer.Save(scene, saved);
		Check(saved.StartsWith("format 1 0\n") && SceneSerializer.Load(loaded, saved) && loaded.SerializedFormat == 1,
			"schema one scene header round trip");
		let child = loaded.FindById(42);
		Check(child != null && child.Transform.Parent?.GameObject == loaded.FindById(41) &&
			child.Transform.LocalPosition == Vector3(3,4,5) && child.Transform.LocalScale == Vector3(2,3,4),
			"hierarchy, ids, off-plane position and scale survive reopen");
		Check(saved.Contains("component Missing.FormatProbe enabled 1\nfield opaque \"keep this\"\n"),
			"existing unknown component preservation survives schema one");
		let file = scope $"{dir}/roundtrip.tscene";
		Check(SceneSerializer.SaveToFile(scene, file) && SceneSerializer.LoadFromFile(loaded, file) && loaded.SerializedFormat == 1,
			"actual scene file save/load retains header");
		let prefab = scope $"{dir}/roundtrip.tprefab";
		Check(Prefab.Save(scene.FindById(41), prefab), "prefab file save");
		let target = scope Scene();
		target.CreateGameObject("occupied id");
		let root = Prefab.Create(target, prefab);
		Check(root != null && root.Id != 41 && root.Transform.Children.Count == 1 && target.SerializedFormat == 1,
			"prefab instantiate remaps ids and propagates document format");
		let additive = SceneManager.LoadAdditive(target, file, true);
		Check(additive != null && additive.Transient && additive.Transform.Children.Count == 1 &&
			target.Environment.exposure == 2 && target.SerializedFormat == 1, "valid versioned additive scene loads and applies environment");
		if (additive != null) SceneManager.Unload(additive);
		let asyncLoad = scope SceneLoad(file, target, true, false);
		asyncLoad.[Friend]Read();
		asyncLoad.[Friend]Step(target);
		asyncLoad.[Friend]Step(target);
		Check(asyncLoad.IsDone && !asyncLoad.Failed && asyncLoad.Group != null && target.SerializedFormat == 1,
			"valid versioned async additive scene activates");
		if (asyncLoad.Group != null) SceneManager.Unload(asyncLoad.Group);
		let tree = scope String();
		if (root != null) SceneSerializer.SaveObjectTree(root, tree);
		if (root != null) SceneSerializer.SaveObjectTree(root, tree);
		Check(SceneFormat.Read(tree, var treeMajor) == .None && treeMajor == 1,
			"appending multiple object trees emits one shared header");
		let fragment = scope String("cell 0 0\n");
		SceneSerializer.SaveObjects(scope List<GameObject>()..Add(scene.FindById(41)), fragment);
		let imported = scope List<GameObject>();
		Check(SceneSerializer.LoadObjects(loaded, ""), "empty object fragment accepted");
		let fragmentScene = scope Scene();
		Check(fragment.StartsWith("format 1 0\ncell 0 0\n") && SceneSerializer.LoadObjects(fragmentScene, fragment, imported) &&
			imported.Count == 2 && fragmentScene.SerializedFormat == 1, "streaming/undo fragment keeps format and lists objects");
		let group = scope String(); SceneSerializer.SaveGroup(scene, scene.FindById(41), "group", group);
		Check(SceneFormat.Read(group, var groupMajor) == .None && groupMajor == 1, "additive group save retains format");
		let except = scope String(); SceneSerializer.SaveExcept(scene, scope HashSet<GameObject>(), except);
		Check(except.StartsWith("format 1 0\n"), "streamed main scene retains format");
		Check(SceneSerializer.Load(scene, Legacy) && scene.SerializedFormat == 0, "replace with legacy resets metadata");
		target.Clear();
		Check(target.SerializedFormat == 0, "Clear resets metadata");
	}

	static void Refusal(StringView dir)
	{
		let scene = scope Scene();
		SceneSerializer.Load(scene, Legacy);
		scene.Path.Set("original.tscene");
		scene.StartPlay();
		let original = scene.FindById(41);
		let physics = scene.Physics;
		let planar = scene.Physics2D;
		let before = scope String(); SceneSerializer.Save(scene, before);
		let current = scope String(SceneManager.Current);
		let pending = scope String(SceneManager.Pending);
		defer SceneManager.Load(pending);
		for (let header in StringView[]("format 2 0", "format 1 1", "format broken", "format 1 0\nformat 1 0", "\xEF\xBB\xBFformat 2 0"))
		{
			let invalid = scope $"{Legacy}{header}\n";
			let file = scope $"{dir}/unsupported.tscene";
			Check(File.WriteAllText(file, invalid) case .Ok, "write unsupported input");
			Check(!SceneSerializer.Load(scene, invalid), "replace refuses before Clear");
			Check(!SceneSerializer.LoadFromFile(scene, file), "file load returns failure");
			Check(!SceneSerializer.SaveToFile(scene, file) && !Prefab.Save(original, file), "both save paths refuse unsupported destination");
			let made = scope List<GameObject>(); made.Add(original);
			Check(!SceneSerializer.LoadObjects(scene, invalid, made) && made.Count == 1 && made[0] == original,
				"undo/streaming load preserves caller output on refusal");
			Check(SceneSerializer.Instantiate(scene, invalid) == null && Prefab.Create(scene, file) == null,
				"prefab and remapped load refuse");
			SceneSerializer.LoadEnvironment(scene, invalid);
			Check(SceneManager.LoadAdditive(scene, file, true) == null, "additive refuses without an empty group");
			SceneManager.Load(file);
			Check(!SceneManager.ApplyPending(scene) && SceneManager.Current == current, "pending switch refuses before stopping play");
			let asyncLoad = scope SceneLoad(file, scene, false, false);
			asyncLoad.[Friend]Read();
			Check(!asyncLoad.[Friend]Step(scene) && asyncLoad.Failed, "async load fails before activation");
			let after = scope String(); SceneSerializer.Save(scene, after);
			Check(after == before && scene.FindById(41) == original && scene.Path == "original.tscene" &&
				scene.IsPlaying && scene.Physics == physics && scene.Physics2D == planar,
				"refusal preserves scene bytes, object identity, path, play state and both physics worlds");
			let untouched = scope String();
			Check(File.ReadAllText(file, untouched) case .Ok && untouched == invalid, "rejected source bytes remain intact");
			Prefab.ClearCache();
		}
	}

	public static int Run()
	{
		sFailed = 0;
		let dir = scope $"{Path.GetTempPath(.. scope .())}tallow-d3b-format-{(uint32)Internal.GetTickCountMicro()}";
		Check(Directory.CreateDirectory(dir) case .Ok, "create isolated test folder");
		defer { Prefab.ClearCache(); Directory.DelTree(dir); }
		Parser(); RoundTrip(dir); Refusal(dir);
		Console.WriteLine(scope $"D3b scene-format RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
