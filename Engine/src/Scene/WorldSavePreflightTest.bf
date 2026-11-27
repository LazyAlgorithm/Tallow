using System;
using System.Collections;
using System.IO;

namespace Tallow;

/// D3b streamed persistence prerequisite; this is not a multi-file transaction test.
static class WorldSavePreflightTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D3b world-save preflight: {what}"); }
	}
	static void Write(StringView file, StringView text) => Check(File.WriteAllText(file, text) case .Ok, "write isolated fixture");
	static void Bytes(StringView file, StringView expected)
	{
		let actual = scope String();
		Check(File.ReadAllText(file, actual) case .Ok && actual == expected, "file bytes retained");
	}

	static void Refused(Scene scene, StringView destination)
	{
		let streamer = WorldStreaming.Of(scene);
		let path = scope String(scene.Path);
		let folder = scope String(streamer.Folder);
		let before = scope String(); SceneSerializer.Save(scene, before);
		let state = streamer.SaveState(); defer delete state;
		let cells = scope HashSet<int64>(); for (let key in streamer.Cells) cells.Add(key);
		let nextId = scene.NextId;
		let added = streamer.CellsAdded; let removed = streamer.CellsRemoved;
		Check(!SceneSerializer.SaveToFile(scene, destination), "save reports refusal");
		let after = scope String(); SceneSerializer.Save(scene, after);
		let retained = streamer.SaveState(); defer delete retained;
		Check(path == scene.Path && folder == streamer.Folder && before == after && scene.NextId == nextId,
			"refusal preserves serialized scene, path, folder and next id");
		Check(cells.Count == streamer.Cells.Count && state.loaded.Count == retained.loaded.Count &&
			state.held.Count == retained.held.Count && state.origin == retained.origin &&
			added == streamer.CellsAdded && removed == streamer.CellsRemoved, "refusal preserves membership and counters");
		for (let key in cells) Check(streamer.Cells.Contains(key), "cell retained");
		for (let key in state.loaded) Check(retained.loaded.Contains(key), "loaded cell retained");
		for (let (key, text) in state.held)
			Check(retained.held.TryGetValue(key, let held) && held == text, "held text retained exactly");
	}

	static void Saves(StringView dir)
	{
		let scene = scope Scene();
		scene.Environment.streaming = true;
		scene.Environment.streamCellSize = 10;
		let first = scene.CreateGameObject("First"); first.Transform.Position = .(1,2,1);
		let second = scene.CreateGameObject("Second"); second.Transform.Position = .(21,3,-19);
		let firstId = first.Id; let secondId = second.Id;
		let path = scope $"{dir}/world.tscene";
		Check(SceneSerializer.SaveToFile(scene, path), "create two-cell world");
		let streamer = WorldStreaming.Of(scene);
		let key = WorldStreamer.Key(0,0);
		let other = WorldStreamer.Key(2,-2);
		Check(streamer.Loaded.Count == 2 && streamer.Cells.Count == 2, "new cells registered");
		let cell = streamer.CellFile(key, .. scope .());
		let peer = streamer.CellFile(other, .. scope .());
		let standIn = streamer.StandInFile(key, .. scope .());
		let oldMain = scope String(); File.ReadAllText(path, oldMain).IgnoreError();
		let oldCell = scope String(); File.ReadAllText(cell, oldCell).IgnoreError();
		let oldPeer = scope String(); File.ReadAllText(peer, oldPeer).IgnoreError();
		Write(standIn, "retained stand-in bytes");

		for (let header in StringView[]("format 2 0\n", "format 1 1\n", "format broken\n", "format 1 0\nformat 1 0\n"))
		{
			let future = scope $"{oldCell}{header}";
			Write(cell, future);
			Refused(scene, path);
			Bytes(path, oldMain); Bytes(cell, future); Bytes(peer, oldPeer); Bytes(standIn, "retained stand-in bytes");
		}
		// Emptying a loaded cell would delete its newer document; that must refuse too.
		first.Transform.Position = .(21,2,-19);
		Refused(scene, path);
		first.Transform.Position = .(1,2,1);
		Write(cell, oldCell);

		let copy = scope $"{dir}/copy.tscene";
		let copyFolder = scope $"{dir}/copy.cells";
		Check(Directory.CreateDirectory(copyFolder) case .Ok, "create Save As destination");
		let copyCell = scope $"{copyFolder}/0_0.tcell";
		Write(copyCell, "format 2 0\n");
		Write(copy, "scene \"prior destination\"\n");
		Refused(scene, copy);
		Bytes(copy, "scene \"prior destination\"\n"); Bytes(copyCell, "format 2 0\n"); Bytes(peer, oldPeer);
		File.Delete(copyCell).IgnoreError();
		Check(Directory.CreateDirectory(copyCell) case .Ok, "cell destination is directory");
		Refused(scene, copy);
		Directory.Delete(copyCell).IgnoreError();

		// Unloaded source requirements are checked before merging moved objects into it.
		streamer.Unload(scene, key, false);
		Write(cell, "format 2 0\n");
		let moved = scene.CreateGameObject("Moved into unloaded cell"); moved.Transform.Position = .(2,0,2);
		let fresh = scope $"{dir}/fresh.tscene";
		Refused(scene, path); Refused(scene, fresh);
		Check(!File.Exists(fresh) && !Directory.Exists(scope $"{dir}/fresh.cells"), "refusal creates no Save As files/folders");
		Check(!streamer.LoadNow(scene, key) && scene.FindById(firstId) == null && !streamer.Loaded.Contains(key),
			"synchronous load reports invalid source without membership change");
		File.Delete(cell).IgnoreError();
		Refused(scene, path); Refused(scene, fresh);
		Write(cell, oldCell);
		Check(SceneSerializer.SaveToFile(scene, path) && scene.FindById(firstId) != null && scene.FindById(moved.Id) == moved,
			"valid save merges original unloaded contents with moved object");
		let added = streamer.CellsAdded;
		Check(streamer.LoadNow(scene, key) && streamer.CellsAdded == added, "already loaded retry is idempotent");
		scene.DestroyImmediate(moved);

		// Held editor content must survive format rejection from both loading paths.
		streamer.Unload(scene, key, true);
		let heldState = streamer.SaveState(); defer delete heldState;
		Check(heldState.held.ContainsKey(key), "editor unload holds a cell");
		let heldText = heldState.held[key];
		let validHeld = scope String(heldText);
		heldText.Append("format 2 0\n");
		streamer.RestoreState(heldState);
		Refused(scene, fresh);
		Check(!streamer.LoadNow(scene, key) && streamer.IsHeld(key), "synchronous rejection retains held text");
		let afterLoad = streamer.SaveState(); defer delete afterLoad;
		Check(afterLoad.held[key] == heldText, "synchronous rejection retains exact held bytes");
		let source = scene.CreateGameObject("Source"); source.AddComponent<StreamingSource>();
		streamer.[Friend]mPrimed = true;
		streamer.Update(scene); // Held fragment has no asset dependencies; ready this frame.
		Check(streamer.IsHeld(key) && !streamer.Loaded.Contains(key) && scene.FindById(firstId) == null,
			"background activation rejection retains held text and does not create objects");
		let afterAsync = streamer.SaveState(); defer delete afterAsync;
		Check(afterAsync.held[key] == heldText, "background rejection retains exact held bytes");
		heldText.Set(validHeld); streamer.RestoreState(heldState);
		streamer.[Friend]mPrimed = true;
		streamer.Update(scene);
		Check(!streamer.IsHeld(key) && streamer.Loaded.Contains(key) && scene.FindById(firstId) != null,
			"valid background retry consumes held text after successful activation");
		scene.DestroyImmediate(source);

		// Real Save As: combine held and unloaded cells, reopen and recover both identities.
		streamer.Unload(scene, key, true);
		streamer.Unload(scene, other, false);
		Check(SceneSerializer.SaveToFile(scene, fresh), "save held and unloaded cells under a new name");
		let reopened = scope Scene();
		Check(SceneSerializer.LoadFromFile(reopened, fresh), "reopen copied streamed world");
		let reloaded = WorldStreaming.Of(reopened);
		Check(reloaded.Cells.Count == 2 && reloaded.LoadNow(reopened, key) && reloaded.LoadNow(reopened, other) &&
			reopened.FindById(firstId) != null && reopened.FindById(secondId) != null, "copied cells retain ids and load");
		Check(streamer.Folder == scope $"{dir}/fresh.cells" && !streamer.IsHeld(key), "successful save publishes folder and consumes held text");
		Check(!SceneSerializer.SaveToFile(scene, scope $"{fresh}\0suffix"), "NUL destination refused");
	}

	public static int Run()
	{
		sFailed = 0;
		let dir = scope $"{Path.GetTempPath(.. scope .())}tallow-d3b-world-preflight-{(uint32)Internal.GetTickCountMicro()}";
		Check(Directory.CreateDirectory(dir) case .Ok, "create isolated test directory");
		defer Directory.DelTree(dir);
		Saves(dir);
		Console.WriteLine(scope $"D3b world-save-preflight RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
