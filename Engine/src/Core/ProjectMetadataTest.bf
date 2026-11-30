using System;
using System.IO;

namespace Tallow;

/// D3b1c: transactional project metadata, minimum-revision activation and
/// selected-engine/player attestation. Real files and real saves in temp folders.
static class ProjectMetadataTest
{
	static int sFailed;

	static void Check(bool ok, StringView what)
	{
		if (!ok)
		{
			sFailed++;
			Console.WriteLine(scope $"FAIL: {what}");
		}
	}

	static void Write(StringView path, StringView text)
	{
		let folder = scope String();
		if (Path.GetDirectoryPath(path, folder) case .Ok) Directory.CreateDirectory(folder).IgnoreError();
		if (File.WriteAllText(path, text) case .Err)
			Check(false, scope $"could not write {path}");
	}

	static void Read(StringView path, String text)
	{
		text.Clear();
		File.ReadAllText(path, text).IgnoreError();
	}

	static DateTime Written(StringView path) => File.GetLastWriteTimeUtc(path) case .Ok(let time) ? time : default;

	static void DeleteFolder(StringView folder, int depth)
	{
		if (depth > 16 || !Directory.Exists(folder)) return;
		for (let entry in Directory.EnumerateFiles(folder))
			File.Delete(entry.GetFilePath(.. scope .())).IgnoreError();
		for (let entry in Directory.EnumerateDirectories(folder))
			DeleteFolder(entry.GetFilePath(.. scope .()), depth + 1);
		Directory.Delete(folder).IgnoreError();
	}

	static void SourceEngine(StringView root, uint32 revision)
	{
		Write(scope $"{root}/Engine/src/Core/EngineDataVersion.bf",
			scope $"namespace Tallow;\nstatic class EngineDataVersion\n{{\n\tpublic const uint32 Current = {revision};\n}}\n");
	}

	static void PackagedEngine(StringView root, bool advertise)
	{
		let build = "0123456789abcdef0123456789abcdef01234567";
		if (advertise)
			Write(scope $"{root}/tallow-version.json",
				scope $"{{\n  \"build\": \"{build}\",\n  \"data_revision\": 1,\n  \"engine\": \"Tallow\",\n  \"project_format\": 1,\n  \"version\": \"build\"\n}}\n");
		else
			Write(scope $"{root}/tallow-version.json",
				scope $"{{\n  \"build\": \"{build}\",\n  \"engine\": \"Tallow\",\n  \"project_format\": 1,\n  \"version\": \"build\"\n}}\n");
	}

	static void ProjectFile(StringView project, StringView engine)
	{
		Write(scope $"{project}/project.tallow", scope $"name = Probe\nengine = {engine}\n");
	}

	public static int Run()
	{
		sFailed = 0;
		let root = scope $"{Path.GetTempPath(.. scope .())}tallow-d3b-metadata-{(uint32)Internal.GetTickCountMicro()}";
		let project = scope $"{root}/project";
		let engine = scope $"{root}/engine";
		let oldEngine = scope $"{root}/old-engine";
		let package = scope $"{root}/package";
		let staleEngine = scope $"{root}/stale-engine";
		let freshEngine = scope $"{root}/fresh-engine";
		defer
		{
			ProjectMetadata.Unbind();
			DeleteFolder(root, 0);
		}
		SourceEngine(engine, 1);
		SourceEngine(oldEngine, 0);
		PackagedEngine(package, false);
		Directory.CreateDirectory(project).IgnoreError();
		let original = scope $"name = Probe\nengine = {engine}\n";
		let document = scope $"{project}/project.tallow";
		Write(document, original);

		// Activation publishes the floor atomically, is idempotent, and a failed
		// save puts the previous document back byte-exact.
		ProjectMetadata.Unbind();
		ProjectMetadata.Bind(project, 0);
		let error = scope String();
		uint32 previous = 0;
		Check(ProjectMetadata.Activate(1, out previous, error) && previous == 0,
			"activation raises a legacy project's floor");
		let text = scope String(); Read(document, text);
		Check(text == scope $"minimumEngineDataVersion = 1\n{original}", "activation writes one floor line and keeps settings");
		Check(ProjectMetadata.Published == 1, "the bound floor follows the published document");
		error.Clear(); previous = 0;
		Check(ProjectMetadata.Activate(1, out previous, error) && previous == 1, "activation is idempotent");
		Read(document, text);
		Check(text == scope $"minimumEngineDataVersion = 1\n{original}", "an active floor is not rewritten");
		error.Clear();
		Check(ProjectMetadata.Restore(0, error), "a failed save restores the previous floor");
		Read(document, text);
		Check(text == original, "restoring a floor keeps the other settings bytes");
		Check(ProjectMetadata.Activate(0, out previous, error), "revision zero needs no metadata");
		Read(document, text);
		Check(text == original, "revision zero leaves the document alone");

		// A future or malformed floor on disk refuses activation instead of
		// overwriting it or lowering it.
		let future = scope $"minimumEngineDataVersion = 3\nname = Probe\nengine = {engine}\n";
		Write(document, future);
		ProjectMetadata.Bind(project, 0);
		error.Clear();
		Check(!ProjectMetadata.Activate(1, out previous, error), "a future published floor refuses activation");
		Read(document, text);
		Check(text == future, "a refused activation keeps the document unchanged");
		let malformed = scope $"minimumEngineDataVersion = nope\nname = Probe\n";
		Write(document, malformed);
		error.Clear();
		Check(!ProjectMetadata.Activate(1, out previous, error), "malformed metadata refuses activation");
		Read(document, text);
		Check(text == malformed, "a malformed document is never rewritten");

		// The selected engine is attested, not assumed: an older source checkout
		// and a package without a data revision both refuse activation.
		ProjectFile(project, oldEngine);
		ProjectMetadata.Bind(project, 0);
		Read(document, text);
		let before = scope String(text);
		error.Clear();
		Check(!ProjectMetadata.Activate(1, out previous, error) && error.Contains("supports data revision 0"),
			"an older selected engine refuses activation");
		Read(document, text);
		Check(text == before, "a refused engine attestation keeps project metadata");
		ProjectFile(project, package);
		ProjectMetadata.Bind(project, 0);
		error.Clear();
		Check(!ProjectMetadata.Activate(1, out previous, error), "a package without data_revision is unattested");
		PackagedEngine(package, true);
		error.Clear();
		Check(ProjectMetadata.Activate(1, out previous, error), "a package advertising the revision activates");
		Read(document, text);
		Check(text.StartsWith("minimumEngineDataVersion = 1\n"), "package activation publishes the floor");

		// A source checkout's precompiled player is stale when it was built before
		// the revision-defining source; one built after it is accepted.
		SourceEngine(staleEngine, 1);
		let sourcePath = scope $"{staleEngine}/Engine/src/Core/EngineDataVersion.bf";
		let stalePlayer = scope String(); ProjectMetadata.HostPlayerPath(staleEngine, stalePlayer);
		Write(stalePlayer, "");
		let staleLog = scope $"{stalePlayer}.build.txt";
		Write(staleLog, "IDE Process\n");
		for (int attempt = 0; attempt < 10000; attempt++)
		{
			if (Written(sourcePath) > Written(staleLog)) break;
			SourceEngine(staleEngine, 1);
		}
		ProjectFile(project, staleEngine);
		ProjectMetadata.Bind(project, 0);
		error.Clear();
		Check(!ProjectMetadata.Activate(1, out previous, error) && error.Contains("predates this engine's data revision"),
			"a stale precompiled player refuses activation");
		SourceEngine(freshEngine, 1);
		let freshSource = scope $"{freshEngine}/Engine/src/Core/EngineDataVersion.bf";
		let freshPlayer = scope String(); ProjectMetadata.HostPlayerPath(freshEngine, freshPlayer);
		Write(freshPlayer, "");
		let freshLog = scope $"{freshPlayer}.build.txt";
		Write(freshLog, "IDE Process\n"); // built after the source
		for (int attempt = 0; attempt < 10000; attempt++)
		{
			if (Written(freshLog) >= Written(freshSource)) break;
			Write(freshLog, "IDE Process\n");
		}
		ProjectFile(project, freshEngine);
		ProjectMetadata.Bind(project, 0);
		error.Clear();
		Check(ProjectMetadata.Activate(1, out previous, error), "a player built with the revision activates");

		// A versioned scene save activates the project floor; a failed write puts
		// it back. Legacy (unversioned) saves do not raise it.
		let scenes = scope $"{project}/Scenes";
		Directory.CreateDirectory(scenes).IgnoreError();
		let sceneFile = scope $"{scenes}/Probe.tscene";
		Write(document, original);
		ProjectMetadata.Bind(project, 0);
		{
			let scene = scope Scene();
			scene.SerializedFormat = 1;
			Check(SceneSerializer.SaveToFile(scene, sceneFile), "a versioned scene saves");
			let saved = scope String(); Read(sceneFile, saved);
			Check(saved.StartsWith("format 1 0\n"), "the versioned scene carries the envelope");
			let settings = scope String(); Read(document, settings);
			Check(settings.StartsWith("minimumEngineDataVersion = 1\n"), "a versioned scene save activates revision 1");
			Check(scene.Path == sceneFile, "the scene path changes only after both documents publish");
		}
		Write(document, original);
		ProjectMetadata.Bind(project, 0);
		{
			let scene = scope Scene();
			Check(SceneSerializer.SaveToFile(scene, scope $"{scenes}/Legacy.tscene"), "a legacy scene saves");
			let settings = scope String(); Read(document, settings);
			Check(settings == original, "an unversioned save does not publish a floor");
		}
		Write(document, original);
		ProjectMetadata.Bind(project, 0);
		{
			let scene = scope Scene();
			scene.SerializedFormat = 1;
			let missing = scope $"{root}/missing/Refused.tscene";
			Check(!SceneSerializer.SaveToFile(scene, missing), "a versioned scene in a missing folder is refused");
			let settings = scope String(); Read(document, settings);
			Check(settings == original, "a failed versioned save restores the previous floor");
			Check(scene.Path.IsEmpty, "a failed save leaves the scene path unset");
		}

		if (sFailed == 0) Console.WriteLine("D3b project-metadata RESULT PASS");
		return sFailed == 0 ? 0 : 1;
	}
}
