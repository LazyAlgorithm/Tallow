using System;
using System.Collections;
using System.IO;
using Tallow;

namespace Tallow.Editor;

/// `--asset-test`: no window. A model's bone map goes where its model goes: renamed or moved in the editor, moved
/// outside it, and through a package. Its rig is found whatever the files are called.
static class AssetDatabaseTest
{
	static int sFailed, sChecks;

	static void Check(bool ok, StringView what)
	{
		sChecks++;
		if (ok)
			return;
		sFailed++;
		Console.WriteLine(scope $"FAIL: assets: {what}");
	}

	static void Write(StringView relative, StringView text)
	{
		let full = scope $"{Assets.ProjectPath}/{relative}";
		Directory.CreateDirectory(Path.GetDirectoryPath(full, .. scope .())).IgnoreError();
		File.WriteAllText(full, text).IgnoreError();
	}

	static bool Exists(StringView relative) => File.Exists(scope $"{Assets.ProjectPath}/{relative}");

	static bool Holds(StringView relative, StringView text)
	{
		let found = scope String();
		return (File.ReadAllText(scope $"{Assets.ProjectPath}/{relative}", found) case .Ok) && found == text;
	}

	static bool Move(StringView from, StringView to) =>
		AssetDatabase.Move(scope $"{Assets.ProjectPath}/{from}", scope $"{Assets.ProjectPath}/{to}") case .Ok;

	static void OpenProject(StringView folder)
	{
		Assets.ProjectPath.Set(scope $"{folder}/src");
		Directory.CreateDirectory(Assets.ProjectPath).IgnoreError();
		AssetDatabase.Refresh(false);
	}

	static void Moves()
	{
		Write("Models/hero.glb", "a model");
		Write("Models/hero.bonemap", "by hand");
		AssetDatabase.Refresh(false);
		let id = AssetDatabase.GetId("Models/hero.bonemap", .. scope .());
		Check(Move("Models/hero.glb", "Models/knight.glb") && Holds("Models/knight.bonemap", "by hand") && !Exists("Models/hero.bonemap"), "a renamed model's bone map goes with it");
		Check(!id.IsEmpty && AssetDatabase.GetId("Models/knight.bonemap", .. scope .()) == id && Exists("Models/knight.bonemap.tmeta") && !Exists("Models/hero.bonemap.tmeta"), "and stays the asset it was");
		Check(Move("Models/knight.glb", "People/Old/knight.glb") && Holds("People/Old/knight.bonemap", "by hand"), "into another folder too");
		Check(Move("People", "Crew") && Holds("Crew/Old/knight.bonemap", "by hand"), "and with the folder they are in");

		// Outside the editor, with the ID file or without (then the file has to keep its name).
		for (let suffix in StringView[?]("", ".tmeta"))
			File.Move(scope $"{Assets.ProjectPath}/Crew/Old/knight.glb{suffix}", scope $"{Assets.ProjectPath}/Crew/ada.glb{suffix}").IgnoreError();
		AssetDatabase.Refresh();
		Check(Holds("Crew/ada.bonemap", "by hand") && !Exists("Crew/Old/knight.bonemap"), "a model moved outside the editor gets its bone map back");
		File.Move(scope $"{Assets.ProjectPath}/Crew/ada.glb", scope $"{Assets.ProjectPath}/ada.glb").IgnoreError();
		AssetDatabase.Refresh();
		Check(Holds("ada.bonemap", "by hand") && AssetDatabase.GetId("ada.bonemap", .. scope .()) == id, "without its ID file as well");

		Write("ada.fbx", "the same model");
		Check(Move("ada.glb", "eve.glb") && Holds("ada.bonemap", "by hand") && Holds("eve.bonemap", "by hand"), "two models of one name keep a bone map each");
		Write("eve.bonemap", "another");
		Check(Move("ada.fbx", "eve.fbx") && Holds("eve.bonemap", "another") && Holds("ada.bonemap", "by hand"), "one that is there already is not written over");
		Write("crate.tmesh", "a mesh");
		Write("crate.bonemap", "not its");
		Check(Move("crate.tmesh", "box.tmesh") && Exists("crate.bonemap"), "a mesh has none");
	}

	/// The rigs found for a model, likeliest first: "a.trig b.trig".
	static bool Rigs(StringView model, StringView expected)
	{
		let rigs = AssetDatabase.FindRigs(model, .. scope List<String>());
		defer { ClearAndDeleteItems!(rigs); }
		let found = scope String();
		for (let rig in rigs)
			found.AppendF("{}{}", found.IsEmpty ? "" : " ", rig);
		if (found != expected)
			Console.WriteLine(scope $"  {model} has '{found}', not '{expected}'");
		return found == expected;
	}

	static void RigFiles()
	{
		const String Weights = "template Humanoid\nvertices 1\nw 0 0:1\n";
		// As older versions wrote them: the rig does not say which copy it made.
		Write("Rigs/dog.glb", "a model");
		Write("Rigs/dog.trig", scope $"# Tallow rig\nsource \"Rigs/dog.glb\"\n{Weights}");
		Write("Rigs/dog_Rigged.glb", "a rigged copy");
		AssetDatabase.Refresh(false);
		Check(Rigs("Rigs/dog.glb", "Rigs/dog.trig") && Rigs("Rigs/dog_Rigged.glb", "Rigs/dog.trig"), "a rig is found by its model and by the copy it made");
		Check(Move("Rigs/dog.glb", "Rigs/wolf.glb") && Holds("Rigs/wolf.trig", scope $"# Tallow rig\nsource \"Rigs/wolf.glb\"\nrigged \"Rigs/dog_Rigged.glb\"\n{Weights}") && !Exists("Rigs/dog.trig"), "a renamed model's rig goes with it, weights and all");
		Check(Rigs("Rigs/wolf.glb", "Rigs/wolf.trig") && Rigs("Rigs/dog_Rigged.glb", "Rigs/wolf.trig"), "and is still the rig of the copy an object plays");
		Check(Move("Rigs/dog_Rigged.glb", "Heroes/Fenrir.glb") && Rigs("Heroes/Fenrir.glb", "Rigs/wolf.trig"), "also when that is renamed");
		Check(Move("Rigs/wolf.trig", "Rigs/mine.trig") && Rigs("Heroes/Fenrir.glb", "Rigs/mine.trig") && Rigs("Rigs/wolf.glb", "Rigs/mine.trig"), "or the rig");

		// Each of the three first, of an old rig.
		for (let first in StringView[?]("cat.trig", "cat_Rigged.glb"))
		{
			Write("cat.glb", "a model");
			Write("cat.trig", scope $"# Tallow rig\nsource \"cat.glb\"\n{Weights}");
			Write("cat_Rigged.glb", "a rigged copy");
			AssetDatabase.Refresh(false);
			let ending = first.Substring(first.LastIndexOf('.'));
			Check(Move(first, scope $"Old/lion{ending}"), "one of an old rig's files is renamed");
			let rig = scope String(first == "cat.trig" ? "Old/lion.trig" : "cat.trig"), copy = scope String(first == "cat.trig" ? "cat_Rigged.glb" : "Old/lion.glb");
			Check(Rigs("cat.glb", rig) && Rigs(copy, rig), scope $"an old rig is found after {first} is renamed");
			for (let file in StringView[?]("cat.glb", rig, copy))
				AssetDatabase.Delete(scope $"{Assets.ProjectPath}/{file}").IgnoreError();
		}

		// Outside the editor.
		Write("fox.glb", "a model");
		Write("fox.trig", scope $"# Tallow rig\nsource \"fox.glb\"\n{Weights}");
		Write("fox_Rigged.glb", "a rigged copy");
		AssetDatabase.Refresh();
		for (let suffix in StringView[?]("", ".tmeta"))
		{
			File.Move(scope $"{Assets.ProjectPath}/fox.glb{suffix}", scope $"{Assets.ProjectPath}/vixen.glb{suffix}").IgnoreError();
			File.Move(scope $"{Assets.ProjectPath}/fox_Rigged.glb{suffix}", scope $"{Assets.ProjectPath}/Reynard.glb{suffix}").IgnoreError();
		}
		AssetDatabase.Refresh();
		Check(Rigs("vixen.glb", "vixen.trig") && Rigs("Reynard.glb", "vixen.trig"), "both of a rig's models renamed outside the editor");

		// A model that is not a .glb, whose copy was rigged again because its rig was not found.
		Write("scene.trig", scope $"source \"scene.gltf\"\n{Weights}");
		Write("scene_Rigged.trig", "source \"scene_Rigged.glb\"\ntemplate Quadruped\n");
		Check(Rigs("scene_Rigged.glb", "scene.trig scene_Rigged.trig"), "the rig that made a copy comes before one made for it");
		Write("other.glb", "another model of the name");
		Write("other.trig", scope $"source \"elsewhere.glb\"\n{Weights}");
		Check(Rigs("other.glb", "") && Move("other.glb", "one.glb") && Exists("other.trig"), "a rig that is another model's is not taken for its name");
	}

	static void Packages(StringView folder)
	{
		let error = scope String();
		let file = scope $"{folder}/Eve.tpackage";
		let picked = scope List<AssetPackages.ExportItem>();
		defer { ClearAndDeleteItems!(picked); }
		AssetPackages.CollectExport(StringView[?]("eve.glb"), true, picked);
		Check(picked.Count == 2 && picked[1].path == "eve.bonemap", "a model is exported with its bone map");
		let made = scope AssetPackages.Manifest();
		made.name.Set("Eve");
		made.version.Set("1");
		AssetDatabase.Refresh(false);
		Check(AssetPackages.Export(file, made, StringView[?]("eve.glb", "eve.bonemap"), error) case .Ok, scope $"a package is written ({error})");

		let pack = scope PackFile();
		let manifest = scope AssetPackages.Manifest();
		if (AssetPackages.Open(file, pack, manifest, error) case .Err)
		{
			Check(false, scope $"and opened ({error})");
			return;
		}
		let plan = scope List<AssetPackages.ImportItem>();
		defer { ClearAndDeleteItems!(plan); }
		/// What the package would do with the bone map here.
		bool Plans(StringView into, StringView target, AssetPackages.ImportState state)
		{
			ClearAndDeleteItems!(plan);
			AssetPackages.PlanImport(pack, manifest, into, plan);
			for (let item in plan)
			{
				if (item.entry.path == "eve.bonemap")
				{
					if (item.target == target && item.state == state && item.include == (state == .New || state == .Changed))
						return true;
					Console.WriteLine(scope $"  {item.target}, {item.state}, {item.include ? "taken" : "left"}");
				}
			}
			return false;
		}

		OpenProject(scope $"{folder}/two");
		Check(Plans("Bought", "Bought/eve.bonemap", .New), "a bone map is imported");
		AssetPackages.ApplyImport(pack, manifest, plan, file, ?, error);
		Check(Holds("Bought/eve.bonemap", "another") && Move("Bought/eve.glb", "People/ada.glb") && Holds("People/ada.bonemap", "another"), scope $"beside its model, and goes where that goes ({error})");
		Check(Plans("", "People/ada.bonemap", .Same), "it is found there again");
		Write("People/ada.bonemap", "changed here");
		Check(Plans("", "People/ada.bonemap", .Changed), "and brought back to what the package has");
		File.Delete(scope $"{Assets.ProjectPath}/People/ada.bonemap.tmeta").IgnoreError();
		AssetDatabase.Refresh(false);
		Check(Plans("", "People/ada.bonemap", .Conflict), "but one made here is not written over");

		OpenProject(scope $"{folder}/three");
		Write("eve.glb", "someone else");
		AssetDatabase.Refresh(false);
		Check(Plans("", "eve 1.bonemap", .New), "under its model's new name where another model has the old one");
	}

	public static int Run()
	{
		sFailed = 0;
		sChecks = 0;
		let folder = Path.GetTempPath(.. scope .());
		folder.AppendF("tallow-asset-test-{}", DateTime.UtcNow.Ticks);
		OpenProject(scope $"{folder}/one");
		Moves();
		RigFiles();
		Packages(folder);
		Directory.DelTree(folder).IgnoreError();
		Console.WriteLine(scope $"assets: {sChecks - sFailed} of {sChecks} checks passed");
		return sFailed > 0 ? 1 : 0;
	}
}
