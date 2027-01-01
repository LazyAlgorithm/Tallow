using System;
using System.Collections;
using Tallow;
using System.IO;

namespace Tallow.Editor;

/// --prefab-links-test: placed prefabs follow their file and keep what was changed on them (PrefabLinks.bf).
static class PrefabLinksTest
{
	static int sFailed;

	static void Check(bool ok, StringView what)
	{
		if (!ok) sFailed++;
		Console.WriteLine(scope $"{ok ? "PASS" : "FAIL"}: {what}");
	}

	const String Lamp = """
		object 1 parent 0 active 1 name "Lamp"
		transform 0 0 0 0 0 0 1 1 1 1
		component Tallow.CSharpBehaviour enabled 1
		field scriptType "Game.Lamp"
		field fieldOverrides "power	1\\nspeed	2\\n"
		field referenceNames "bulb"
		field referenceTargets 1 2 -1
		object 2 parent 1 active 1 name "Bulb"
		transform 0 1 0 0 0 0 1 1 1 1
		component Tallow.MeshRenderer enabled 1
		field mesh "builtin:cube"
		field roughness 0.9
		object 3 parent 1 active 1 name "Foot"
		transform 0 0 0 0 0 0 1 1 1 1

		""";
	// Power and the bulb's roughness change, the foot goes, and a shade comes.
	const String Changed = """
		object 1 parent 0 active 1 name "Lamp"
		transform 0 0 0 0 0 0 1 1 1 1
		component Tallow.CSharpBehaviour enabled 1
		field scriptType "Game.Lamp"
		field fieldOverrides "power	5\\nspeed	6\\n"
		field referenceNames "bulb;shade"
		field referenceTargets 2 2 -1 9 -1
		object 2 parent 1 active 1 name "Bulb"
		transform 0 3 0 0 0 0 1 1 1 1
		component Tallow.MeshRenderer enabled 1
		field mesh "builtin:sphere"
		field roughness 0.4
		object 9 parent 2 active 1 name "Shade"
		transform 0 0 0 0 0 0 1 1 1 1

		""";

	static GameObject Named(Scene scene, StringView name, GameObject under)
	{
		for (let child in under.Transform.Children)
		{
			if (child.GameObject.Name == name) return child.GameObject;
			if (let found = Named(scene, name, child.GameObject)) return found;
		}
		return null;
	}

	static void Follow(Scene scene)
	{
		let text = scope String();
		SceneSerializer.Save(scene, text);
		PrefabLinks.RecordLive(scene, text);
		text.Clear();
		SceneSerializer.Save(scene, text);
		uint32 next = scene.NextId;
		PrefabLinks.Update(text, ref next, true);
		SceneSerializer.Load(scene, text);
	}

	public static int Run()
	{
		Prefab.KeepLinks = true;
		let folder = scope $"{Path.GetTempPath(.. scope .())}/tallow-prefab-links-{Platform.BfpProcess_GetCurrentId()}";
		Directory.CreateDirectory(scope $"{folder}/src").IgnoreError();
		defer { Directory.DelTree(folder).IgnoreError(); }
		Assets.ProjectPath.Set(scope $"{folder}/src");
		let file = scope $"{Assets.ProjectPath}/lamp.tprefab";
		File.WriteAllText(file, Lamp).IgnoreError();
		let scene = scope Scene();
		let plain = PrefabLinks.Place(scene, "lamp.tprefab"), mine = PrefabLinks.Place(scene, "lamp.tprefab"), free = PrefabLinks.Place(scene, "lamp.tprefab");
		uint32[3] ids = .(plain.Id, mine.Id, free.Id);
		mine.Transform.Position = .(7, 0, 0);
		mine.Name.Set("Mine");
		mine.GetComponent<CSharpBehaviour>().fieldOverrides.Set("power\t3\nspeed\t2\n");
		Named(scene, "Bulb", mine).Transform.LocalPosition = .(0, 2, 0);
		let extra = scene.CreateGameObject("Extra");
		extra.Transform.SetParent(Named(scene, "Foot", mine).Transform, false);
		PrefabLinks.Unlink(free);

		bool Steady()
		{
			let text = scope String();
			SceneSerializer.Save(scene, text);
			PrefabLinks.RecordLive(scene, text);
			text.Clear();
			SceneSerializer.Save(scene, text);
			uint32 next = scene.NextId;
			return !PrefabLinks.Update(text, ref next, true);
		}
		Check(Steady(), "nothing changes while the prefab is the same");

		File.WriteAllText(file, Changed).IgnoreError();
		Follow(scene);
		Check(Steady(), "nor once it was followed");
		GameObject Root(int i) => scene.FindById(ids[i]);
		let a = Root(0), b = Root(1), c = Root(2);
		Check(a.GetComponent<CSharpBehaviour>().fieldOverrides == "power\t5\nspeed\t6\n", "script values follow");
		Check(Named(scene, "Bulb", a).Transform.LocalPosition.y == 3 && Named(scene, "Bulb", a).GetComponent<MeshRenderer>().mesh == "builtin:sphere", "objects inside follow");
		Check(Named(scene, "Foot", a) == null && Named(scene, "Shade", a) != null, "objects come and go");
		Check(a.GetComponent<CSharpBehaviour>().ReferenceTarget("shade") == Named(scene, "Shade", a) &&
			b.GetComponent<CSharpBehaviour>().ReferenceTarget("bulb") == Named(scene, "Bulb", b), "references point at its own objects");
		Check(b.Name == "Mine" && b.Transform.Position.x == 7, "its own name and place stay");
		Check(b.GetComponent<CSharpBehaviour>().fieldOverrides == "power\t3\nspeed\t6\n", "a changed value stays and the others follow");
		Check(Named(scene, "Bulb", b).Transform.LocalPosition.y == 2 && Named(scene, "Bulb", b).GetComponent<MeshRenderer>().mesh == "builtin:sphere", "the same for an object inside");
		Check(Named(scene, "Extra", b)?.Transform.Parent?.GameObject == b, "an object added under one that went moves to the top");
		Check(Named(scene, "Foot", c) != null && c.GetComponent<CSharpBehaviour>().fieldOverrides == "power\t1\nspeed\t2\n", "an unlinked one stays");

		scene.DestroyImmediate(Named(scene, "Shade", a));
		Follow(scene);
		Check(Named(scene, "Shade", Root(0)) == null && Named(scene, "Shade", Root(1)) != null, "one deleted here does not come back");
		// Back as it was: what was changed here is still kept.
		File.WriteAllText(file, Lamp).IgnoreError();
		Follow(scene);
		Check(Root(1).GetComponent<CSharpBehaviour>().fieldOverrides == "power\t3\nspeed\t2\n" && Named(scene, "Foot", Root(0)) != null, "a second change is followed too");

		// A prefab in a prefab, in a scene file that is not open.
		let post = scope String();
		let stage = scope Scene();
		let root = stage.CreateGameObject("Post");
		PrefabLinks.Place(stage, "lamp.tprefab").Transform.SetParent(root.Transform, false);
		Prefab.Save(root, scope $"{Assets.ProjectPath}/post.tprefab");
		let closed = scope Scene();
		PrefabLinks.Place(closed, "post.tprefab");
		SceneSerializer.SaveToFile(closed, scope $"{Assets.ProjectPath}/closed.tscene");
		File.WriteAllText(file, Changed).IgnoreError();
		PrefabLinks.UpdateProject();
		File.ReadAllText(scope $"{Assets.ProjectPath}/closed.tscene", post).IgnoreError();
		Check(post.Contains("name \"Shade\"") && post.Contains("power\t5"), "a prefab in a prefab reaches scenes that are not open");
		Console.WriteLine(scope $"prefab links: {sFailed == 0 ? "PASS" : "FAIL"}");
		return sFailed == 0 ? 0 : 1;
	}
}
