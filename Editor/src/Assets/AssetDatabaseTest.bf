using System;
using System.Collections;
using System.IO;
using Tallow;

namespace Tallow.Editor;

/// `--asset-test`: no window. A model's bone map goes where its model goes: renamed or moved in the editor, moved
/// outside it, and through a package.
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
		Packages(folder);
		Directory.DelTree(folder).IgnoreError();
		Console.WriteLine(scope $"assets: {sChecks - sFailed} of {sChecks} checks passed");
		return sFailed > 0 ? 1 : 0;
	}
}
