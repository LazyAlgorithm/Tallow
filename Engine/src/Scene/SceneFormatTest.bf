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
		Check(SceneFormat.Read("format 2 0", var revisionTwo) == .None && revisionTwo == 2, "revision 2 is accepted");
		Check(SceneFormat.Read("format 3 0", var future) == .UnsupportedMajor, "future major refused");
		Check(SceneFormat.Read("\xEF\xBB\xBFformat 3 0", var bom) == .UnsupportedMajor, "BOM cannot hide a future header");
		Check(SceneFormat.Read("format 0 0", var zero) == .UnsupportedMajor, "explicit zero header is not defined");
		Check(SceneFormat.Read("format 1 1", var minor) == .UnsupportedMinor, "future additive minor refused until lossless editing exists");
		Check(SceneFormat.Read(scope $"{Legacy}format 3 0\n", var late) == .UnsupportedMajor,
			"entire document scanned before any objects can load");
		Check(SceneFormat.Read("field message \"format 3 0\"\n", var field) == .None && field == 0,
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
		for (let header in StringView[]("format 3 0", "format 1 1", "format broken", "format 1 0\nformat 1 0", "\xEF\xBB\xBFformat 3 0"))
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

	// A document carrying an explicit shared physics pose owner advertises data
	// revision 2: it is written as format 2 0, so a revision-1 engine refuses it
	// instead of silently dropping `poseowner`. Revision-1 owner content written
	// before this gate still loads and upgrades on its next save.
	static void Ownership(StringView dir)
	{
		let scene = scope Scene();
		let owner = scene.CreateGameObject("owner");
		owner.Transform.physicsPoseOwner = .Physics2D;
		let text = scope String();
		SceneSerializer.Save(scene, text);
		Check(text.StartsWith("format 2 0\n") && text.Contains("poseowner 2\n"),
			"owner content is written as revision 2");
		Check(SceneFormat.DataRevision(text) == 2, "owner content declares revision 2");
		let loaded = scope Scene();
		Check(SceneSerializer.Load(loaded, text) && loaded.SerializedFormat == 2 &&
			loaded.Objects[0].Transform.physicsPoseOwner == .Physics2D, "revision-2 owner content reloads");
		loaded.Objects[0].Transform.physicsPoseOwner = .Auto;
		let retained = scope String(); SceneSerializer.Save(loaded, retained);
		Check(retained.StartsWith("format 2 0\n") && !retained.Contains("poseowner "),
			"a revision-2 document keeps its revision after the owner is cleared");
		let file = scope $"{dir}/owner.tscene";
		Check(SceneSerializer.SaveToFile(loaded, file) && SceneSerializer.LoadFromFile(loaded, file) &&
			loaded.SerializedFormat == 2, "owner document file round trip keeps revision 2");

		let old = scope String("format 1 0\n");
		old.Append(text.Substring("format 2 0\n".Length));
		Check(SceneFormat.DataRevision(old) == 2, "revision-1 owner content declares revision 2");
		Check(SceneFormat.Accept(old, var oldMajor) && oldMajor == 1, "revision-1 owner content is still readable");
		let migrated = scope Scene();
		Check(SceneSerializer.Load(migrated, old) && migrated.SerializedFormat == 1 &&
			migrated.Objects[0].Transform.physicsPoseOwner == .Physics2D, "revision-1 owner content loads");
		let upgraded = scope String(); SceneSerializer.Save(migrated, upgraded);
		Check(upgraded.StartsWith("format 2 0\n"), "the next save upgrades owner content to revision 2");

		let plain = scope Scene();
		plain.CreateGameObject("plain");
		let plainText = scope String(); SceneSerializer.Save(plain, plainText);
		Check(!plainText.StartsWith("format ") && SceneFormat.DataRevision(plainText) == 0,
			"untouched legacy content stays schema 0");
	}

	static void AtomicFiles(StringView dir)
	{
		let scene = scope Scene();
		SceneSerializer.Load(scene, scope $"format 1 0\n{Legacy}");
		let file = scope $"{dir}/atomic.tscene";
		Check(SceneSerializer.SaveToFile(scene, file), "atomic create scene");
		scene.FindById(41).Transform.LocalPosition = .(8,9,10);
		Check(SceneSerializer.SaveToFile(scene, file), "atomic replace existing scene");
		let loaded = scope Scene();
		Check(SceneSerializer.LoadFromFile(loaded, file) && loaded.FindById(41).Transform.LocalPosition == Vector3(8,9,10),
			"replacement reopens as complete current document");
		let before = scope String(); SceneSerializer.Save(scene, before);
		let failed = scope $"{dir}/missing/atomic.tscene";
		Check(!SceneSerializer.SaveToFile(scene, failed) && scene.Path == file, "failed save retains scene path");
		let after = scope String(); SceneSerializer.Save(scene, after);
		Check(before == after && !File.Exists(failed), "failed create retains scene and creates no destination");
		let prefab = scope $"{dir}/atomic.tprefab";
		Check(Prefab.Save(scene.FindById(41), prefab), "atomic prefab create");
		let target = scope Scene();
		let first = Prefab.Create(target, prefab);
		Check(first != null && first.Transform.LocalPosition == Vector3(8,9,10), "prime prefab cache");
		scene.FindById(41).Transform.LocalPosition = .(11,12,13);
		Check(Prefab.Save(scene.FindById(41), prefab), "atomic prefab replacement");
		let second = Prefab.Create(target, prefab);
		Check(second != null && second.Transform.LocalPosition == Vector3(11,12,13), "successful replace invalidates prefab cache");
		Check(!Prefab.Save(scene.FindById(41), failed), "prefab failed create reported");
		let third = Prefab.Create(target, prefab);
		Check(third != null && third.Transform.LocalPosition == Vector3(11,12,13), "failed save leaves existing prefab usable");
		let empty = scope $"{dir}/empty.tscene";
		Check(SceneDocumentFile.Write(empty, ""), "empty document saves atomically");
		let bytes = scope String();
		Check(File.ReadAllText(empty, bytes) case .Ok && bytes.IsEmpty, "empty save has no BOM or extra bytes");
		Check(!SceneDocumentFile.Write(scope $"{file}\0suffix", "bad"), "embedded NUL cannot redirect the save");
		bytes.Clear();
		Check(File.ReadAllText(file, bytes) case .Ok && bytes == before, "invalid path preserves original file bytes");
		Console.WriteLine(scope $"D3b atomic-scene-save RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
	}

	public static int Run()
	{
		sFailed = 0;
		let dir = scope $"{Path.GetTempPath(.. scope .())}tallow-d3b-format-{(uint32)Internal.GetTickCountMicro()}";
		Check(Directory.CreateDirectory(dir) case .Ok, "create isolated test folder");
		defer { Prefab.ClearCache(); Directory.DelTree(dir); }
		Parser(); RoundTrip(dir); Ownership(dir); Refusal(dir); AtomicFiles(dir);
		Console.WriteLine(scope $"D3b scene-format RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
