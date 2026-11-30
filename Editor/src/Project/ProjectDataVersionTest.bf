using System;
using System.IO;
using Tallow;

namespace Tallow.Editor;

/// Real settings save/relocation gate; only runs with the existing conformance flag.
static class ProjectDataVersionTest
{
	public static int Run()
	{
		int failed = 0;
		let dir = scope $"{Path.GetTempPath(.. scope .())}tallow-d3b-project-version-{(uint32)Internal.GetTickCountMicro()}";
		Directory.CreateDirectory(dir).IgnoreError();
		let file = scope $"{dir}/project.tallow";
		defer
		{
			ProjectMetadata.Unbind();
			File.Delete(file).IgnoreError();
			Directory.Delete(dir).IgnoreError();
		}
		let engine = scope String();
		ProjectGenerator.FindEngineRoot(engine);
		let text = scope $"minimumEngineDataVersion = 1\nname = VersionProbe\nengine = {engine}\n";
		File.WriteAllText(file, text).IgnoreError();
		let project = scope Project();
		if (!project.Load(dir) || project.MinimumEngineDataVersion != 1) failed++;
		// Loading binds the document later scene/prefab saves publish revisions to.
		if (!ProjectMetadata.Bound || ProjectMetadata.Published != 1) failed++;
		project.Name.Set("SavedProbe");
		project.MinimumEngineDataVersion = 0; // A settings edit cannot lower an existing requirement.
		project.Save();
		let saved = scope String(); File.ReadAllText(file, saved).IgnoreError();
		let reopened = scope Project();
		if (!saved.Contains("minimumEngineDataVersion = 1\n") || !saved.Contains("name = SavedProbe\n") ||
			!reopened.Load(dir) || reopened.MinimumEngineDataVersion != 1) failed++;
		// Refuse before relocation can rewrite an unknown requirement.
		let future = "minimumEngineDataVersion = 3\nname = Future\nengine = /missing/tallow\n";
		File.WriteAllText(file, future).IgnoreError();
		let refused = scope Project();
		if (refused.Load(dir)) failed++;
		project.Save();
		saved.Clear(); File.ReadAllText(file, saved).IgnoreError();
		if (saved != future) failed++;
		let malformed = "minimumEngineDataVersion = nope\nname = Malformed\n";
		File.WriteAllText(file, malformed).IgnoreError();
		if (refused.Load(dir)) failed++;
		project.Save();
		saved.Clear(); File.ReadAllText(file, saved).IgnoreError();
		if (saved != malformed) failed++;
		File.WriteAllText(file, scope $"name = Legacy\nengine = {engine}\n").IgnoreError();
		let legacy = scope Project();
		if (!legacy.Load(dir) || legacy.MinimumEngineDataVersion != 0) failed++;
		legacy.Save();
		saved.Clear(); File.ReadAllText(file, saved).IgnoreError();
		if (saved.Contains("minimumEngineDataVersion")) failed++;
		Console.WriteLine(scope $"D3b project minimum-engine RESULT {(failed == 0 ? "PASS" : "FAIL")}");
		return failed == 0 ? 0 : 1;
	}
}
