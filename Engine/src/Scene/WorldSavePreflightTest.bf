using System;
using System.Collections;
using System.IO;

namespace Tallow;

/// D3b streamed persistence prerequisite; includes whole-world save rollback/recovery.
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
		Check(File.ReadAllText(file, actual) case .Ok && actual == expected, scope $"file bytes retained: {file}");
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

		for (let header in StringView[]("format 3 0\n", "format 1 1\n", "format broken\n", "format 1 0\nformat 1 0\n"))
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
		Write(copyCell, "format 3 0\n");
		Write(copy, "scene \"prior destination\"\n");
		Refused(scene, copy);
		Bytes(copy, "scene \"prior destination\"\n"); Bytes(copyCell, "format 3 0\n"); Bytes(peer, oldPeer);
		File.Delete(copyCell).IgnoreError();
		Check(Directory.CreateDirectory(copyCell) case .Ok, "cell destination is directory");
		Refused(scene, copy);
		Directory.Delete(copyCell).IgnoreError();

		// Unloaded source requirements are checked before merging moved objects into it.
		streamer.Unload(scene, key, false);
		Write(cell, "format 3 0\n");
		let moved = scene.CreateGameObject("Moved into unloaded cell"); moved.Transform.Position = .(2,0,2);
		let fresh = scope $"{dir}/fresh.tscene";
		Refused(scene, path); Refused(scene, fresh);
		Check(!File.Exists(fresh) && !Directory.Exists(scope $"{dir}/fresh.cells"), "refusal creates no Save As files/folders");
		Check(!streamer.LoadNow(scene, key) && scene.FindById(firstId) == null && !streamer.Loaded.Contains(key),
			"synchronous load reports invalid source without membership change");
		File.Delete(cell).IgnoreError();
		Refused(scene, path); Refused(scene, fresh);
		Write(cell, oldCell);
		Check(SceneSerializer.SaveToFile(scene, path) && scene.FindById(firstId) == null && scene.FindById(moved.Id) == moved &&
			streamer.IsHeld(key) && !streamer.Loaded.Contains(key),
			"valid save merges offline contents without activating them");
		let added = streamer.CellsAdded;
		Check(streamer.LoadNow(scene, key) && scene.FindById(firstId) != null && streamer.CellsAdded == added + 1,
			"explicit load activates only the offline residents");
		Check(streamer.LoadNow(scene, key) && streamer.CellsAdded == added + 1, "already loaded retry is idempotent");
		scene.DestroyImmediate(moved);

		// Held editor content must survive format rejection from both loading paths.
		streamer.Unload(scene, key, true);
		let heldState = streamer.SaveState(); defer delete heldState;
		Check(heldState.held.ContainsKey(key), "editor unload holds a cell");
		let heldText = heldState.held[key];
		let validHeld = scope String(heldText);
		heldText.Append("format 3 0\n");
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

	// Real OS failures after format preflight. Disk rollback is deliberately not asserted:
	// prior individual cell replacements can succeed before a later failure.
	static void IOFailures(StringView dir)
	{
		let scene = scope Scene();
		scene.Environment.streaming = true;
		scene.Environment.streamCellSize = 10;
		let first = scene.CreateGameObject("IO First"); first.Transform.Position = .(1,2,1);
		let second = scene.CreateGameObject("IO Second"); second.Transform.Position = .(21,3,1);
		let firstId = first.Id;
		let path = scope $"{dir}/io.tscene";
		Check(SceneSerializer.SaveToFile(scene, path), "create IO world");
		let streamer = WorldStreaming.Of(scene);
		let key = WorldStreamer.Key(0,0);
		let other = WorldStreamer.Key(2,0);
		let main = scope String(); File.ReadAllText(path, main).IgnoreError();
		let originalFolder = scope String(streamer.Folder);
		let destination = scope $"{dir}/io-copy.tscene";
		let folder = scope $"{dir}/io-copy.cells";
		Write(folder, "folder is occupied by a file");
		Refused(scene, destination);
		Bytes(folder, "folder is occupied by a file"); Bytes(path, main);
		Check(!File.Exists(destination), "folder failure never publishes main");
		File.Delete(folder).IgnoreError();
		Check(Directory.CreateDirectory(folder) case .Ok, "create IO target folder");

		// A stand-in deletion failure must propagate, including a nonempty directory.
		let standIn = scope $"{folder}/0_0.standin.tmesh";
		Check(Directory.CreateDirectory(standIn) case .Ok, "create blocked stand-in");
		Write(scope $"{standIn}/blocker", "do not delete");
		Refused(scene, destination);
		Bytes(scope $"{standIn}/blocker", "do not delete"); Bytes(path, main);
		Check(!File.Exists(destination), "stand-in failure never publishes main");
		File.Delete(scope $"{standIn}/blocker").IgnoreError();
		let renderer = first.AddComponent<MeshRenderer>(); renderer.mesh.Set("builtin:cube");
		Refused(scene, destination); // Atomic stand-in rename onto a directory fails too.
		Check(!File.Exists(destination), "stand-in write failure never publishes main");
		Directory.Delete(standIn).IgnoreError();
		Check(SceneSerializer.SaveToFile(scene, destination), "mesh stand-in save succeeds after correction");
		Check(File.Exists(standIn), "mesh stand-in bytes published");
		// Return to the original source to test failure retaining a different folder.
		Check(SceneSerializer.SaveToFile(scene, path), "return to original world source");
		File.Delete(destination).IgnoreError();
		main.Clear(); File.ReadAllText(path, main).IgnoreError();

		// The cells can succeed while the final main rename fails. Held content and
		// the original folder must survive so the Save As can be retried.
		streamer.Unload(scene, key, true);
		streamer.Unload(scene, other, false);
		Check(Directory.CreateDirectory(destination) case .Ok, "block final main rename");
		Refused(scene, destination);
		Check(streamer.IsHeld(key) && streamer.Folder == originalFolder && Directory.Exists(destination),
			"main failure retains held input and original unloaded source folder");
		Bytes(path, main);
		Directory.Delete(destination).IgnoreError();

		// Source stand-ins are disposable caches. Even an unreadable/stale source
		// must not prevent rebuilding a mesh-free cell from its authoritative text.
		let sourceStandIn = streamer.StandInFile(other, .. scope .());
		Check(Directory.CreateDirectory(sourceStandIn) case .Ok, "block obsolete source stand-in");
		Write(scope $"{folder}/2_0.standin.tmesh", "obsolete destination cache");
		Check(SceneSerializer.SaveToFile(scene, destination), "retry rebuilds from retained held and unloaded inputs");
		Check(!File.Exists(scope $"{folder}/2_0.standin.tmesh") && Directory.Exists(sourceStandIn),
			"mesh-free unloaded cell removes destination cache without reading obsolete source");
		Directory.Delete(sourceStandIn).IgnoreError();
		Check(!streamer.IsHeld(key) && streamer.Folder == folder, "successful main publication commits bookkeeping");
		let reopened = scope Scene();
		Check(SceneSerializer.LoadFromFile(reopened, destination) &&
			WorldStreaming.Of(reopened).LoadNow(reopened, key) && WorldStreaming.Of(reopened).LoadNow(reopened, other),
			"successful retry reopens both cells");

		// A missing optional stand-in is valid and clears stale Save As output.
		let third = scope $"{dir}/io-third.tscene";
		let thirdFolder = scope $"{dir}/io-third.cells";
		Check(Directory.CreateDirectory(thirdFolder) case .Ok, "create stale copy folder");
		File.Delete(scope $"{folder}/2_0.standin.tmesh").IgnoreError();
		Write(scope $"{thirdFolder}/2_0.standin.tmesh", "stale destination");
		Check(SceneSerializer.SaveToFile(scene, third) && !File.Exists(scope $"{thirdFolder}/2_0.standin.tmesh"),
			"absent optional source removes stale destination and succeeds");
		// Empty loaded cells report delete failures and retain loaded membership.
		Check(streamer.LoadNow(scene, key), "load cell before emptying");
		let loaded = scene.FindById(firstId);
		Check(loaded != null, "find cell object");
		if (loaded != null) scene.DestroyImmediate(loaded);
		let emptyStandIn = streamer.StandInFile(key, .. scope .());
		File.Delete(emptyStandIn).IgnoreError();
		Check(Directory.CreateDirectory(emptyStandIn) case .Ok, "block emptied stand-in deletion");
		Refused(scene, third);
		Check(streamer.Loaded.Contains(key), "failed deletion retains loaded cell membership");
		Directory.Delete(emptyStandIn).IgnoreError();
		Check(SceneSerializer.SaveToFile(scene, third) && !streamer.Cells.Contains(key) && !streamer.Loaded.Contains(key),
			"retry commits empty cell removal");
		Console.WriteLine(scope $"D3b world-save-io RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
	}

	static void HeldStandIns(StringView dir)
	{
		let scene = scope Scene();
		scene.Environment.streaming = true;
		scene.Environment.streamCellSize = 100;
		let root = scene.CreateGameObject("Held mesh root");
		root.Transform.Position = .(12,3,14);
		root.Transform.LocalScale = .(2,1,3);
		let child = scene.CreateGameObject("Held mesh child");
		child.Transform.SetParent(root.Transform, false);
		child.Transform.LocalPosition = .(2,1,3);
		let renderer = child.AddComponent<MeshRenderer>();
		renderer.mesh.Set("builtin:cube"); renderer.color = .(0.2f,0.6f,0.8f,1);
		let hidden = scene.CreateGameObject("Inactive mesh");
		hidden.Transform.SetParent(root.Transform, false);
		hidden.AddComponent<MeshRenderer>().mesh.Set("builtin:cube");
		hidden.SetActive(false);
		let path = scope $"{dir}/held-mesh.tscene";
		Check(SceneSerializer.SaveToFile(scene, path), "save loaded mesh reference");
		let streamer = WorldStreaming.Of(scene);
		let key = WorldStreamer.Key(0,0);
		let reference = scope String();
		Check(File.ReadAllText(streamer.StandInFile(key, .. scope .()), reference) case .Ok && !reference.IsEmpty,
			"read loaded stand-in reference");
		let rootId = root.Id;
		streamer.Unload(scene, key, true);
		let before = streamer.SaveState(); defer delete before;
		// A non-render component with bogus fields must never be loaded or validated
		// by the projection. Its original text must still be written without loss.
		before.held[key].Append("component Tallow.Rigidbody enabled 1\nfield mass 0\n");
		streamer.RestoreState(before);
		let projection = scope Scene();
		Check(SceneSerializer.LoadStandInObjects(projection, before.held[key]) &&
			projection.Components<Rigidbody>(.. scope .()).Count == 0 && projection.FindById(rootId) != null,
			"render projection preserves ids and excludes physics components");
		let copy = scope $"{dir}/held-mesh-copy.tscene";
		let folder = scope $"{dir}/held-mesh-copy.cells";
		Check(Directory.CreateDirectory(folder) case .Ok, "create held mesh destination");
		let standIn = scope $"{folder}/0_0.standin.tmesh";
		Check(Directory.CreateDirectory(standIn) case .Ok, "block held mesh replacement");
		Refused(scene, copy);
		Check(!File.Exists(copy) && scene.FindById(rootId) == null, "held mesh failure never activates objects or publishes main");
		Directory.Delete(standIn).IgnoreError();
		Write(standIn, "stale destination");
		Check(SceneSerializer.SaveToFile(scene, copy), "held mesh Save As retry succeeds");
		Bytes(standIn, reference);
		Bytes(scope $"{folder}/0_0.tcell", before.held[key]);
		Check(scene.FindById(rootId) == null && streamer.Loaded.Count == 0 && !streamer.IsHeld(key),
			"held bake does not activate objects or loaded membership");
		let reopened = scope Scene();
		Check(SceneSerializer.LoadFromFile(reopened, copy), "reopen held mesh world");
		let reloaded = WorldStreaming.Of(reopened);
		reloaded.ShowAllStandIns(reopened);
		Check(reloaded.HasStandIn(reopened, key), "reopened held mesh has visible stand-in");
		// Same-path save must remove stale geometry when held content has no meshes.
		Check(streamer.LoadNow(scene, key), "activate held mesh for removal");
		let loaded = scene.FindById(rootId);
		Check(loaded != null, "held root identity retained");
		if (loaded != null) scene.DestroyImmediate(loaded);
		let empty = scene.CreateGameObject("No mesh"); empty.Transform.Position = .(12,0,14);
		streamer.Unload(scene, key, true);
		Check(SceneSerializer.SaveToFile(scene, copy) && !File.Exists(standIn), "held mesh-free save removes stale stand-in");
		Console.WriteLine(scope $"D3b held-standins RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
	}

	static void FloatingOrigin(StringView dir)
	{
		let scene = scope Scene();
		scene.Environment.streaming = true;
		scene.Environment.streamCellSize = 100;
		let root = scene.CreateGameObject("Absolute cell root");
		root.Transform.Position = .(12,3,14);
		root.Transform.LocalScale = .(2,1,3);
		let child = scene.CreateGameObject("Local child");
		child.Transform.SetParent(root.Transform, false);
		child.Transform.LocalPosition = .(2,1,3);
		child.AddComponent<MeshRenderer>().mesh.Set("builtin:cube");
		let anchor = scene.CreateGameObject("Always loaded anchor");
		anchor.AlwaysLoaded = true; anchor.Transform.Position = .(7,8,9);
		let rootId = root.Id; let childId = child.Id; let anchorId = anchor.Id;
		let path = scope $"{dir}/origin.tscene";
		Check(SceneSerializer.SaveToFile(scene, path), "save absolute origin reference");
		let streamer = WorldStreaming.Of(scene);
		let key = WorldStreamer.Key(0,0);
		let cell = scope String(); File.ReadAllText(streamer.CellFile(key, .. scope .()), cell).IgnoreError();
		let mesh = scope String(); File.ReadAllText(streamer.StandInFile(key, .. scope .()), mesh).IgnoreError();
		let main = scope String(); File.ReadAllText(path, main).IgnoreError();
		streamer.ShiftOrigin(scene, .(100,20,-200));
		Check(SceneSerializer.SaveToFile(scene, path), "save loaded shifted world");
		Bytes(streamer.CellFile(key, .. scope .()), cell);
		Bytes(streamer.StandInFile(key, .. scope .()), mesh);
		Bytes(path, main);
		Check(root.Transform.Position == Vector3(-88,-17,214) && child.Transform.LocalPosition == Vector3(2,1,3),
			"save does not mutate live shifted hierarchy");
		streamer.Unload(scene, key, true);
		let held = streamer.SaveState(); defer delete held;
		Check(held.held[key] == cell, "hold after shift stores absolute root and local child");
		streamer.ShiftOrigin(scene, .(-300,5,400));
		let copy = scope $"{dir}/origin-copy.tscene";
		Check(SceneSerializer.SaveToFile(scene, copy), "held Save As after another shift");
		Bytes(streamer.CellFile(key, .. scope .()), cell);
		Bytes(streamer.StandInFile(key, .. scope .()), mesh);
		Check(scene.FindById(rootId) == null && streamer.Loaded.Count == 0, "shifted held save stays unloaded");
		Check(streamer.LoadNow(scene, key), "reload canonical cell into shifted scene");
		let loaded = scene.FindById(rootId);
		Check(loaded != null && loaded.Transform.Position == Vector3(212,-22,-186) &&
			scene.FindById(childId)?.Transform.LocalPosition == Vector3(2,1,3), "reload subtracts current origin once");
		// Hold, change origin, then activate without any intervening disk save.
		streamer.Unload(scene, key, true);
		streamer.ShiftOrigin(scene, .(100,-25,-200));
		Check(streamer.LoadNow(scene, key) && scene.FindById(rootId)?.Transform.Position == Vector3(112,3,14),
			"held activation after origin change subtracts origin once");
		Check(SceneSerializer.SaveToFile(scene, copy), "save after repeated held activation");
		Bytes(streamer.CellFile(key, .. scope .()), cell);
		Bytes(streamer.StandInFile(key, .. scope .()), mesh);
		let reopened = scope Scene();
		Check(SceneSerializer.LoadFromFile(reopened, copy), "reopen shifted world at zero origin");
		Check(WorldStreaming.Of(reopened).LoadNow(reopened, key) &&
			reopened.FindById(rootId)?.Transform.Position == Vector3(12,3,14) &&
			reopened.FindById(anchorId)?.Transform.Position == Vector3(7,8,9) &&
			reopened.FindById(childId)?.Transform.LocalPosition == Vector3(2,1,3),
			"reopen preserves absolute cell and always-loaded poses and child local pose");
		Console.WriteLine(scope $"D3b floating-origin-save RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
	}

	static void FolderMesh(StringView file, StringView expected)
	{
		let text = scope String();
		Check(File.ReadAllText(file, text) case .Ok, "read folder stand-in");
		let actualMesh = scope EditMesh(); let expectedMesh = scope EditMesh();
		Check(actualMesh.Read(text) && expectedMesh.Read(expected) &&
			actualMesh.positions.Count == expectedMesh.positions.Count, "folder stand-in vertex count");
		if (actualMesh.positions.Count != expectedMesh.positions.Count) return;
		float delta = 0;
		for (int i < actualMesh.positions.Count)
		{
			delta = Math.Max(delta, (actualMesh.positions[i] - expectedMesh.positions[i]).Length);
			actualMesh.positions[i] = .Zero; expectedMesh.positions[i] = .Zero;
		}
		Check(delta < 0.0001f, "folder stand-in geometry matches within floating-point tolerance");
		let actualRest = scope String(); let expectedRest = scope String();
		actualMesh.Write(actualRest); expectedMesh.Write(expectedRest);
		Check(actualRest == expectedRest, "folder stand-in topology, colors and material settings match exactly");
		Console.WriteLine(scope $"D3b held-folders max vertex delta {delta}");
	}

	static void HeldFolders(StringView dir)
	{
		let scene = scope Scene();
		scene.Environment.streaming = true;
		scene.Environment.streamCellSize = 100;
		let folder = scene.CreateGameObject("External folder"); folder.IsFolder = true;
		folder.Transform.Position = .(10,2,10);
		folder.Transform.LocalScale = .(2,1,3);
		folder.Transform.LocalRotation = Quaternion.Euler(.(0,90,0));
		let nested = scene.CreateGameObject("Nested folder", folder.Transform); nested.IsFolder = true;
		nested.Transform.LocalPosition = .(1,2,1);
		let root = scene.CreateGameObject("Parented cell root", nested.Transform);
		root.Transform.LocalPosition = .(1,3,1);
		let child = scene.CreateGameObject("Parented mesh", root.Transform);
		child.Transform.LocalPosition = .(1,1,1);
		child.AddComponent<MeshRenderer>().mesh.Set("builtin:cube");
		let peer = scene.CreateGameObject("Other cell", folder.Transform);
		peer.Transform.Position = .(220,0,20);
		peer.AddComponent<MeshRenderer>().mesh.Set("builtin:sphere");
		let rootId = root.Id; let childId = child.Id; let nestedId = nested.Id;
		let position = root.Transform.Position;
		let path = scope $"{dir}/folders.tscene";
		Check(SceneSerializer.SaveToFile(scene, path), "save loaded folder reference");
		let streamer = WorldStreaming.Of(scene);
		let key = streamer.CellOf(scene, position);
		let cell = scope String(); File.ReadAllText(streamer.CellFile(key, .. scope .()), cell).IgnoreError();
		let mesh = scope String(); File.ReadAllText(streamer.StandInFile(key, .. scope .()), mesh).IgnoreError();
		Check(!mesh.IsEmpty, "folder reference has geometry");
		streamer.ShiftOrigin(scene, .(100,20,-200));
		streamer.Unload(scene, key, true);
		let held = streamer.SaveState(); defer delete held;
		Check(held.held[key] == cell, "held folder child retains local pose and external parent id");
		streamer.ShiftOrigin(scene, .(-300,5,400));
		let copy = scope $"{dir}/folders-copy.tscene";
		Check(SceneSerializer.SaveToFile(scene, copy), "held folder Save As across origin shifts");
		Bytes(streamer.CellFile(key, .. scope .()), cell);
		FolderMesh(streamer.StandInFile(key, .. scope .()), mesh);
		Check(scene.FindById(rootId) == null && !streamer.Loaded.Contains(key) &&
			folder.Transform.Position == Vector3(210,-23,-190), "folder projection never activates cell or mutates live folder");
		let reopened = scope Scene();
		Check(SceneSerializer.LoadFromFile(reopened, copy) && WorldStreaming.Of(reopened).LoadNow(reopened, key),
			"reopen folder world and activate original cell");
		Check(reopened.FindById(rootId)?.Transform.Parent?.GameObject.Id == nestedId &&
			(reopened.FindById(rootId).Transform.Position - position).Length < 0.001f &&
			reopened.FindById(childId)?.Transform.LocalPosition == Vector3(1,1,1),
			"folder reopen retains parent references, absolute and local poses");

		// A held child follows edits to its still-loaded folder on activation. Its
		// freshly baked stand-in must use exactly that same pose and visibility.
		Check(streamer.LoadNow(scene, key), "load folder cell for edit coverage");
		streamer.Unload(scene, key, true);
		folder.Transform.LocalPosition += .(3,4,5);
		nested.Transform.LocalScale = .(1,2,1);
		nested.Transform.LocalRotation = Quaternion.Euler(.(0,0,90));
		Check(SceneSerializer.SaveToFile(scene, copy), "save held cell after external folder edits");
		let movedMesh = scope String(); File.ReadAllText(streamer.StandInFile(key, .. scope .()), movedMesh).IgnoreError();
		Check(!movedMesh.IsEmpty && movedMesh != mesh, "folder edits change held geometry");
		Check(streamer.LoadNow(scene, key) && SceneSerializer.SaveToFile(scene, copy), "save activated edited folder cell");
		FolderMesh(streamer.StandInFile(key, .. scope .()), movedMesh);
		Bytes(streamer.CellFile(key, .. scope .()), cell);
		Check(scene.FindById(rootId)?.Transform.Parent == nested.Transform &&
			scene.FindById(rootId)?.Transform.LocalPosition == Vector3(1,3,1), "activation retains external parent and local pose after edits");

		folder.SetActive(false);
		Check(SceneSerializer.SaveToFile(scene, copy) && !File.Exists(streamer.StandInFile(key, .. scope .())),
			"loaded stand-in respects inactive external ancestor");
		streamer.Unload(scene, key, true);
		Check(SceneSerializer.SaveToFile(scene, copy) && !File.Exists(streamer.StandInFile(key, .. scope .())),
			"held stand-in respects inactive external ancestor");
		Check(streamer.LoadNow(scene, key), "load hidden folder cell");
		streamer.Unload(scene, key, true);
		folder.SetActive(true);
		Check(SceneSerializer.SaveToFile(scene, copy), "held stand-in follows ancestor reactivation");
		FolderMesh(streamer.StandInFile(key, .. scope .()), movedMesh);
		Console.WriteLine(scope $"D3b held-folders RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
	}

	static void UnloadedStandIns(StringView dir)
	{
		let path = scope $"{dir}/unloaded.tscene";
		uint32 rootId; uint32 folderId;
		let key = WorldStreamer.Key(0,0);
		let cell = scope String(); let originalMesh = scope String();
		{
			let source = scope Scene();
			source.Environment.streaming = true; source.Environment.streamCellSize = 100;
			let folder = source.CreateGameObject("Disk ancestor"); folder.IsFolder = true;
			folder.Transform.Position = .(10,2,10); folderId = folder.Id;
			let root = source.CreateGameObject("Disk mesh", folder.Transform); rootId = root.Id;
			root.Transform.LocalPosition = .(2,3,2);
			root.AddComponent<MeshRenderer>().mesh.Set("builtin:cube");
			root.AddComponent<Rigidbody>();
			Check(SceneSerializer.SaveToFile(source, path), "create unloaded mesh reference");
			let stream = WorldStreaming.Of(source);
			File.ReadAllText(stream.CellFile(key, .. scope .()), cell).IgnoreError();
			File.ReadAllText(stream.StandInFile(key, .. scope .()), originalMesh).IgnoreError();
		}
		let scene = scope Scene();
		Check(SceneSerializer.LoadFromFile(scene, path), "open disk-only world");
		let stream = WorldStreaming.Of(scene);
		let folder = scene.FindById(folderId);
		Check(folder != null && scene.FindById(rootId) == null && stream.Loaded.Count == 0 && !stream.IsHeld(key),
			"cell begins disk-only with live external folder");
		stream.ShowAllStandIns(scene);
		Check(stream.HasStandIn(scene, key), "original cached stand-in visible");
		stream.ShiftOrigin(scene, .(100,20,-200));
		folder.Transform.LocalPosition += .(3,4,5);
		folder.Transform.LocalScale = .(2,1,3);
		folder.Transform.LocalRotation = Quaternion.Euler(.(0,0,90));
		let nextId = scene.NextId;
		Check(SceneSerializer.SaveToFile(scene, path), "same-path unloaded save after folder pose edit");
		Check(!stream.HasStandIn(scene, key), "successful save retires stale live stand-in");
		let movedMesh = scope String(); File.ReadAllText(stream.StandInFile(key, .. scope .()), movedMesh).IgnoreError();
		Check(!movedMesh.IsEmpty && movedMesh != originalMesh, "unloaded geometry follows current ancestor");
		Bytes(stream.CellFile(key, .. scope .()), cell);
		Check(scene.FindById(rootId) == null && stream.Loaded.Count == 0 && !stream.IsHeld(key) &&
			scene.NextId == nextId && scene.Components<Rigidbody>(.. scope .()).Count == 0,
			"projection never activates body, consumes ids or changes membership");
		stream.ShowAllStandIns(scene);
		Check(stream.HasStandIn(scene, key), "updated stand-in can be shown");
		let copy = scope $"{dir}/unloaded-copy.tscene";
		folder.SetActive(false);
		Check(SceneSerializer.SaveToFile(scene, copy) && !File.Exists(stream.StandInFile(key, .. scope .())),
			"unloaded Save As removes geometry hidden by external ancestor");
		Bytes(stream.CellFile(key, .. scope .()), cell);
		folder.SetActive(true);
		Check(SceneSerializer.SaveToFile(scene, copy), "unloaded reactivation rebuilds missing cache");
		FolderMesh(stream.StandInFile(key, .. scope .()), movedMesh);
		// Failure cannot publish a new source path or change disk-only membership.
		let failed = scope $"{dir}/unloaded-failed.tscene";
		let blocked = scope $"{dir}/unloaded-failed.cells/0_0.standin.tmesh";
		Check(Directory.CreateDirectory(blocked) case .Ok, "block unloaded destination stand-in");
		Refused(scene, failed);
		Check(!File.Exists(failed), "unloaded stand-in error prevents main publication");
		Directory.Delete(blocked).IgnoreError();
		Check(SceneSerializer.SaveToFile(scene, failed), "unloaded projection retries after IO correction");
		FolderMesh(stream.StandInFile(key, .. scope .()), movedMesh);
		let reopened = scope Scene();
		Check(SceneSerializer.LoadFromFile(reopened, failed), "reopen projected disk-only Save As");
		let reloaded = WorldStreaming.Of(reopened);
		Check(reloaded.LoadNow(reopened, key) && reopened.FindById(rootId)?.Transform.Parent?.GameObject.Id == folderId,
			"disk-only save retains activation and external parent identity");
		Check(SceneSerializer.SaveToFile(reopened, failed), "save activated disk-only reference");
		FolderMesh(reloaded.StandInFile(key, .. scope .()), movedMesh);
		Console.WriteLine(scope $"D3b unloaded-standins RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
	}

	static void CellHierarchy(StringView dir)
	{
		let path = scope $"{dir}/hierarchy.tscene";
		let copy = scope $"{dir}/hierarchy-copy.tscene";
		let key = WorldStreamer.Key(0,0);
		let scene = scope Scene();
		scene.Environment.streaming = true; scene.Environment.streamCellSize = 100;
		let folder = scene.CreateGameObject("Required ancestor"); folder.IsFolder = true;
		folder.Transform.LocalPosition = .(10,2,10);
		let folderId = folder.Id;
		let root = scene.CreateGameObject("Required child", folder.Transform);
		root.Transform.LocalPosition = .(2,3,2);
		root.AddComponent<MeshRenderer>().mesh.Set("builtin:cube");
		root.AddComponent<Rigidbody>();
		let rootId = root.Id;
		Check(SceneSerializer.SaveToFile(scene, path), "create hierarchy reference");
		let stream = WorldStreaming.Of(scene);
		let cell = stream.CellFile(key, .. scope .());
		let valid = scope String(); File.ReadAllText(cell, valid).IgnoreError();
		let main = scope String(); File.ReadAllText(path, main).IgnoreError();
		let mesh = scope String(); File.ReadAllText(stream.StandInFile(key, .. scope .()), mesh).IgnoreError();
		stream.Unload(scene, key, false);
		// Even valid-version input must be checked completely before entity creation.
		void Invalid(StringView text)
		{
			Write(cell, text);
			Refused(scene, path); Refused(scene, copy);
			let nextId = scene.NextId;
			Check(!stream.LoadNow(scene, key) && scene.FindById(rootId) == null &&
				scene.NextId == nextId && stream.Loaded.Count == 0 && scene.Components<Rigidbody>(.. scope .()).Count == 0,
				"invalid cell never creates entities, bodies or changes membership");
			Bytes(path, main); Bytes(cell, text);
			Bytes(stream.StandInFile(key, .. scope .()), mesh);
			Check(!File.Exists(copy), "hierarchy preflight never publishes Save As");
		}
		Invalid(scope $"object {rootId} parent 999999 active 1 name \"Missing\"\n");
		Invalid(scope $"object {rootId} parent {rootId} active 1 name \"Self\"\n");
		Invalid(scope $"object {rootId} parent 900 active 1 name \"A\"\nobject 900 parent {rootId} active 1 name \"B\"\n");
		Invalid(scope $"{valid}object {rootId} parent 0 active 1 name \"Duplicate\"\n");
		Invalid(scope $"{valid}object {folderId} parent 0 active 1 name \"Live collision\"\n");
		Invalid("object invalid parent 0 active 1 name \"Bad ID\"\n");
		Invalid("object 901 parent invalid active 1 name \"Bad parent\"\n");
		Invalid("object 0 parent 0 active 1 name \"Zero\"\n");
		Write(cell, valid);
		// Forward internal references and current external-folder reparenting remain valid.
		Check(SceneSerializer.CanLoadCell(scene,
			scope $"object 902 parent 901 active 1 name \"Child\"\nobject 901 parent {folderId} active 1 name \"Parent\"\n"),
			"forward internal parent references accepted");
		let ancestor = scene.CreateGameObject("New folder"); ancestor.IsFolder = true;
		ancestor.Transform.Position = .(3,4,5);
		folder.Transform.SetParent(ancestor.Transform, false);
		Check(SceneSerializer.SaveToFile(scene, path) && stream.Loaded.Count == 0 && scene.FindById(rootId) == null,
			"current folder reparenting accepted without activating disk cell");
		Check(stream.LoadNow(scene, key) && scene.FindById(rootId)?.Transform.Parent?.GameObject.Id == folderId,
			"activation follows reparented external folder");
		stream.Unload(scene, key, true);
		// Removing a folder while its child is held cannot silently root that child.
		scene.DestroyImmediate(folder);
		let retained = stream.SaveState(); defer delete retained;
		Refused(scene, path); Refused(scene, copy);
		Check(!stream.LoadNow(scene, key) && stream.IsHeld(key) && scene.FindById(rootId) == null,
			"deleted external parent refuses activation and retains held text");
		let after = stream.SaveState(); defer delete after;
		Check(after.held[key] == retained.held[key], "missing-parent failure preserves exact held bytes");
		// The background completion path uses the same preflight and retains held edits.
		let source = scene.CreateGameObject("Hierarchy source"); source.AddComponent<StreamingSource>();
		stream.[Friend]mPrimed = true;
		for (int i = 0; i < 8; i++) stream.Update(scene);
		Check(!stream.Loading && stream.IsHeld(key) && !stream.Loaded.Contains(key) && scene.FindById(rootId) == null,
			"background rejection completes and retains held edits without partial activation");
		scene.DestroyImmediate(source);
		let restored = scene.CreateGameObjectWithId("Restored ancestor", folderId, ancestor.Transform);
		restored.IsFolder = true; restored.Transform.LocalPosition = .(10,2,10);
		// A nonfolder ancestor cannot be reproduced by the render-only projection.
		ancestor.IsFolder = false;
		Refused(scene, copy);
		Check(!stream.LoadNow(scene, key) && stream.IsHeld(key), "nonfolder external ancestry refuses activation");
		ancestor.IsFolder = true;
		Check(SceneSerializer.SaveToFile(scene, copy) && stream.LoadNow(scene, key) && !stream.IsHeld(key),
			"restoring persistent folder ancestry permits save and activation retry");
		Check(scene.FindById(rootId)?.Transform.Parent?.GameObject.Id == folderId &&
			scene.Components<Rigidbody>(.. scope .()).Count == 1, "retry restores parent and one body");
		// Cell identities use the full unsigned range, matching reference fields.
		let high = scope Scene();
		let highParent = high.CreateGameObjectWithId("High folder", 3000000000);
		highParent.IsFolder = true;
		let highText = "object 3000000001 parent 3000000000 active 1 name \"High child\"\ntransform 2 3 4 0 0 0 1 1 1 1\n";
		Check(SceneSerializer.CanLoadCell(high, highText) && SceneSerializer.LoadObjects(high, highText) &&
			high.FindById(3000000001)?.Transform.Parent?.GameObject.Id == 3000000000,
			"unsigned cell object and parent ids survive activation");
		Console.WriteLine(scope $"D3b cell-hierarchy RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
	}

	static void OfflineMerges(StringView dir)
	{
		for (let held in bool[](false, true))
		{
			let scene = scope Scene();
			scene.Environment.streaming = true; scene.Environment.streamCellSize = 100;
			scene.SerializedFormat = 1;
			let folder = scene.CreateGameObject("Merge folder"); folder.IsFolder = true;
			let resident = scene.CreateGameObject("Offline resident", folder.Transform);
			resident.Transform.LocalPosition = .(2,3,2);
			resident.AddComponent<MeshRenderer>().mesh.Set("builtin:cube");
			resident.AddComponent<Rigidbody>();
			let residentId = resident.Id;
			let mover = scene.CreateGameObject("Live newcomer"); mover.Transform.Position = .(210,5,10);
			mover.AddComponent<MeshRenderer>().mesh.Set("builtin:sphere");
			mover.AddComponent<Rigidbody>();
			let moverId = mover.Id;
			let path = scope $"{dir}/merge-{held}.tscene";
			Check(SceneSerializer.SaveToFile(scene, path), "create offline merge fixture");
			let stream = WorldStreaming.Of(scene);
			let key = WorldStreamer.Key(0,0);
			let oldKey = WorldStreamer.Key(2,0);
			if (held) resident.Transform.LocalPosition = .(4,6,4);
			stream.Unload(scene, key, held);
			stream.ShiftOrigin(scene, .(100,20,-200));
			mover.Transform.Position = .(10,7,10) - stream.Origin;
			let before = scope String(); SceneSerializer.Save(scene, before);
			let added = stream.CellsAdded; let removed = stream.CellsRemoved;
			let nextId = scene.NextId;

			let originalCell = scope String(); File.ReadAllText(stream.CellFile(key, .. scope .()), originalCell).IgnoreError();
			let originalStandIn = stream.StandInFile(key, .. scope .());
			File.Delete(originalStandIn).IgnoreError();
			Check(Directory.CreateDirectory(originalStandIn) case .Ok, "block in-place merged stand-in");
			Refused(scene, path);
			Bytes(stream.CellFile(key, .. scope .()), originalCell);
			Directory.Delete(originalStandIn).IgnoreError();
			let destination = scope $"{dir}/merge-copy-{held}.tscene";
			let blocked = scope $"{dir}/merge-copy-{held}.cells/0_0.standin.tmesh";
			Check(Directory.CreateDirectory(blocked) case .Ok, "block merged stand-in destination");
			Refused(scene, destination);
			Check(scene.FindById(residentId) == null && scene.Components<Rigidbody>(.. scope .()).Count == 1,
				"failed merge never activates offline physics components");
			Check(!File.Exists(destination), "failed merge never publishes main");
			Directory.Delete(blocked).IgnoreError();
			Check(SceneSerializer.SaveToFile(scene, destination), "retry isolated offline merge");
			let after = scope String(); SceneSerializer.Save(scene, after);
			Check(before == after && scene.FindById(residentId) == null && scene.FindById(moverId) == mover &&
				scene.NextId == nextId && stream.CellsAdded == added && stream.CellsRemoved == removed &&
				scene.Components<Rigidbody>(.. scope .()).Count == 1,
				"successful merge preserves live identities, poses, counters and physics membership");
			Check(stream.IsHeld(key) && !stream.Loaded.Contains(key) && !stream.Cells.Contains(oldKey),
				"partial cell retains offline residents and retires vacated cell");
			let merged = scope String(); File.ReadAllText(stream.CellFile(key, .. scope .()), merged).IgnoreError();
			let formatError = SceneFormat.Read(merged, var major);
			Check(formatError == .None && major == 1 &&
				merged.Contains("Offline resident") && merged.Contains("Live newcomer"),
				"merged document contains both objects and one valid schema header");
			let mesh = scope String(); File.ReadAllText(stream.StandInFile(key, .. scope .()), mesh).IgnoreError();
			Check(!mesh.IsEmpty, "merged stand-in includes offline and live geometry");
			Check(SceneSerializer.SaveToFile(scene, destination), "repeat partial save without duplication");
			Bytes(stream.CellFile(key, .. scope .()), merged);

			stream.ShowAllStandIns(scene);
			Check(stream.HasStandIn(scene, key), "partial cell has an offline-only stand-in");
			if (stream.[Friend]mStandIns.TryGetValue(key, let standInId))
			{
				let model = scene.FindById(standInId).GetComponent<ModelMesh>();
				Check(model && !model.Edit.faces.IsEmpty, "partial stand-in uses common owned ModelMesh");
				if (model) for (let position in model.Edit.positions)
					Check(position.x < 8, "offline-only mesh excludes already-live newcomer geometry");
			}
			stream.[Friend]HideStandIn(scene, key);
			let snapshot = stream.SaveState(); defer delete snapshot;
			stream.RestoreState(snapshot);
			// Unload the newcomer while residents are still offline; both must survive.
			stream.Unload(scene, key, true);
			Check(scene.FindById(moverId) == null && stream.IsHeld(key), "unload partial live portion");
			Check(SceneSerializer.SaveToFile(scene, destination) && stream.LoadNow(scene, key),
				"save and activate both portions after partial unload");
			Check(scene.FindById(residentId)?.Transform.Parent == folder.Transform && scene.FindById(moverId) != null &&
				scene.FindById(residentId)?.Transform.LocalPosition == (held ? Vector3(4,6,4) : Vector3(2,3,2)) &&
				scene.Components<Rigidbody>(.. scope .()).Count == 2,
				"held edits, parent, ids and bodies retained exactly once");
			Check(SceneSerializer.SaveToFile(scene, destination), "save activated merged reference");
			FolderMesh(stream.StandInFile(key, .. scope .()), mesh);
			let reopened = scope Scene();
			Check(SceneSerializer.LoadFromFile(reopened, destination) && WorldStreaming.Of(reopened).LoadNow(reopened, key) &&
				reopened.FindById(residentId) != null && reopened.FindById(moverId)?.Transform.Position == Vector3(10,7,10),
				"reopen merged save with canonical origin coordinates");
			// Loading only the offline residents into an already partial live scene.
			stream.Unload(scene, key, false);
			let newcomer = scene.CreateGameObject("Second newcomer"); newcomer.Transform.Position = .(11,8,11) - stream.Origin;
			Check(SceneSerializer.SaveToFile(scene, destination) && stream.LoadNow(scene, key) &&
				scene.FindById(residentId) != null && scene.FindById(moverId) != null && !stream.IsHeld(key) &&
				scene.FindById(newcomer.Id) == newcomer, "partial activation loads residents without duplicating live newcomer");
		}
		// Header composition keeps opaque serialized fields and promotes schema zero.
		let legacy = scope String("cell 0 0\nobject 901 parent 0 active 1 name \"Legacy\"\n");
		let composed = WorldStreamer.[Friend]AppendCellText(legacy,
			"format 1 0\nobject 902 parent 0 active 1 name \"Versioned\"\ncomponent Future.Type enabled 1\nfield opaque \"retained\"\n");
		let formatError = SceneFormat.Read(legacy, var version);
		Check(composed && formatError == .None && version == 1 && legacy.Contains("field opaque \"retained\""),
			"merge promotes legacy header and retains opaque component text");
		Console.WriteLine(scope $"D3b offline-merges RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
	}

	static void PartialTransitions(StringView dir)
	{
		for (let hold in bool[](false, true))
		{
			let scene = scope Scene();
			scene.Environment.streaming = true; scene.Environment.streamCellSize = 100;
			let resident = scene.CreateGameObject("Transition resident");
			resident.Transform.Position = .(1,2,1); resident.AddComponent<Rigidbody>();
			let residentId = resident.Id;
			let mover = scene.CreateGameObject("Transition newcomer");
			mover.Transform.Position = .(201,3,1); mover.AddComponent<Rigidbody>();
			let moverId = mover.Id;
			let path = scope $"{dir}/transitions-{hold}.tscene";
			Check(SceneSerializer.SaveToFile(scene, path), "save transition fixture");
			let stream = WorldStreaming.Of(scene); let key = WorldStreamer.Key(0,0);
			stream.Unload(scene, key, false);
			mover.Transform.Position = .(2,3,1);
			Check(SceneSerializer.SaveToFile(scene, path) && stream.IsHeld(key), "prepare partial transition cell");
			let state = stream.SaveState(); defer delete state;
			// Model an in-flight request that has captured only the offline resident.
			stream.[Friend]mLoading[key] = new CellLoad(stream.CellFile(key, .. scope .()), state.held[key]);
			mover.Transform.Position = .(3,7,1);
			stream.Unload(scene, key, hold);
			Check(!stream.[Friend]mLoading.ContainsKey(key), "unload cancels superseded partial-cell request");
			Check(scene.FindById(moverId) == null && scene.FindById(residentId) == null && stream.IsHeld(key),
				"unload retains both partial fragments without activating bodies");
			let source = scene.CreateGameObject("Transition source"); source.Transient = true;
			source.AddComponent<StreamingSource>();
			stream.[Friend]mPrimed = true;
			let added = stream.CellsAdded;
			stream.Update(scene);
			Check(stream.Loaded.Contains(key) && !stream.IsHeld(key) && stream.CellsAdded == added + 1 &&
				scene.FindById(residentId) != null && scene.FindById(moverId)?.Transform.Position == Vector3(3,7,1) &&
				scene.Components<Rigidbody>(.. scope .()).Count == 2,
				"background activation loads both fragments and latest runtime pose exactly once");
			stream.Update(scene);
			Check(stream.CellsAdded == added + 1 && scene.Components<Rigidbody>(.. scope .()).Count == 2,
				"background completion is idempotent");
			// A fully loaded runtime cell discards transient edits on ordinary eviction.
			scene.FindById(moverId)?.Transform.Position = .(4,9,1);
			stream.Unload(scene, key, false);
			Check(!stream.IsHeld(key) && stream.LoadNow(scene, key) &&
				scene.FindById(moverId)?.Transform.Position == Vector3(2,3,1),
				"fully loaded runtime eviction restores last saved pose");
			// Saving a new partial composition cancels a captured earlier fragment.
			stream.Unload(scene, key, true);
			let newcomer = scene.CreateGameObject("Third transition resident"); newcomer.Transform.Position = .(5,6,1);
			let heldState = stream.SaveState(); defer delete heldState;
			stream.[Friend]mLoading[key] = new CellLoad(stream.CellFile(key, .. scope .()), heldState.held[key]);
			Check(SceneSerializer.SaveToFile(scene, path) && !stream.[Friend]mLoading.ContainsKey(key),
				"save cancels old partial-cell request after publication");
			stream.[Friend]mPrimed = true;
			stream.Update(scene);
			Check(stream.Loaded.Contains(key) && !stream.IsHeld(key) && scene.FindById(newcomer.Id) == newcomer &&
				scene.FindById(residentId) != null && scene.FindById(moverId) != null &&
				scene.Components<Rigidbody>(.. scope .()).Count == 2,
				"background partial activation preserves already-live newcomer");
		}
		Console.WriteLine(scope $"D3b partial-transitions RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
	}

	static void RangeWithdrawal(StringView dir)
	{
		for (let held in bool[](false, true))
		for (int mode < 4)
		{
			let scene = scope Scene();
			scene.Environment.streaming = true; scene.Environment.streamCellSize = 100;
			scene.Environment.streamLoadRadius = 40; scene.Environment.floatingOrigin = 0;
			let resident = scene.CreateGameObject("Withdrawn resident");
			resident.Transform.Position = .(1,2,1); resident.AddComponent<Rigidbody>();
			let id = resident.Id;
			let path = scope $"{dir}/withdrawal-{held}-{mode}.tscene";
			Check(SceneSerializer.SaveToFile(scene, path), "save range-withdrawal fixture");
			let stream = WorldStreaming.Of(scene); let key = WorldStreamer.Key(0,0);
			stream.Unload(scene, key, held);
			let state = stream.SaveState(); defer delete state;
			let cellText = scope String(); File.ReadAllText(stream.CellFile(key, .. scope .()), cellText).IgnoreError();
			// Held requests are immediately readable; disk requests use the real IO thread.
			stream.[Friend]mLoading[key] = new CellLoad(stream.CellFile(key, .. scope .()), held ? state.held[key] : null);
			let source = scene.CreateGameObject("Withdrawal source"); source.Transient = true;
			let control = source.AddComponent<StreamingSource>();
			source.Transform.Position = .(130,0,1);
			if (mode == 0) source.Transform.Position = .(200,0,1);
			if (mode == 1) source.SetActive(false);
			if (mode == 2) scene.Environment.streamLoadRadius = 0;
			if (mode == 3)
			{
				source.Transform.Position = .(200,0,1);
				control.extraRadius = 80; // 100 m from cell, inside radius 40 + 80 before withdrawal.
				control.extraRadius = 0;
			}
			stream.[Friend]mPrimed = true;
			let added = stream.CellsAdded; let removed = stream.CellsRemoved;
			stream.Update(scene);
			Check(!stream.Loading && !stream.Loaded.Contains(key) && scene.FindById(id) == null &&
				scene.Components<Rigidbody>(.. scope .()).IsEmpty && stream.CellsAdded == added && stream.CellsRemoved == removed,
				"withdrawn request never activates an offline body or changes counters");
			let retained = stream.SaveState(); defer delete retained;
			Check(stream.IsHeld(key) == held && (!held || retained.held[key] == state.held[key]),
				"withdrawal retains held edits exactly");
			Bytes(stream.CellFile(key, .. scope .()), cellText);
			// A second source still needs this cell: cancelling one source must not cancel its peer.
			let peer = scene.CreateGameObject("Remaining source"); peer.Transient = true;
			peer.Transform.Position = .(200,0,1); peer.AddComponent<StreamingSource>().extraRadius = 120;
			// Reuse the normal request path, including a real disk read where applicable.
			for (int attempt < 2000)
			{
				stream.Update(scene);
				if (stream.Loaded.Contains(key)) break;
				System.Threading.Thread.Sleep(1);
			}
			Check(stream.Loaded.Contains(key) && scene.FindById(id)?.Transform.Position == Vector3(1,2,1) &&
				!stream.IsHeld(key) && scene.Components<Rigidbody>(.. scope .()).Count == 1 && stream.CellsAdded == added + 1,
				"remaining source extra radius loads original identity and body exactly once");
			stream.Update(scene);
			Check(stream.CellsAdded == added + 1 && scene.Components<Rigidbody>(.. scope .()).Count == 1,
				"re-request completion is idempotent");
		}
		Console.WriteLine(scope $"D3b range-withdrawal RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
	}

	static void SourceChanges(StringView dir)
	{
		// The IO thread has finished, but dependency adoption delays activation.
		// Change the authoritative source in that interval, including equal-size edits.
		for (int mode < 6)
		{
			let scene = scope Scene();
			scene.Environment.streaming = true; scene.Environment.streamCellSize = 100;
			scene.Environment.streamLoadRadius = 40; scene.Environment.floatingOrigin = 0;
			let resident = scene.CreateGameObject("Changed resident");
			resident.Transform.Position = .(1,2,1); resident.AddComponent<Rigidbody>();
			resident.AddComponent<MeshRenderer>().mesh.Set("builtin:cube");
			let id = resident.Id;
			let path = scope $"{dir}/source-change-{mode}.tscene";
			Check(SceneSerializer.SaveToFile(scene, path), "save source-change fixture");
			let stream = WorldStreaming.Of(scene); let key = WorldStreamer.Key(0,0);
			let file = stream.CellFile(key, .. scope .());
			let meshPath = scope $"{dir}/source-change-{mode}.tmesh";
			WriteMesh(meshPath);
			let original = scope String(); File.ReadAllText(file, original).IgnoreError();
			// A real model reference keeps completion waiting for actual decoding and adoption.
			original.Replace("builtin:cube", meshPath);
			Write(file, original);
			resident.Transform.Position = .(1,9,1);
			let units = scope List<GameObject>(); units.Add(resident);
			let latest = scope String("cell 0 0\n"); SceneSerializer.SaveObjects(units, latest);
			latest.Replace("builtin:cube", meshPath);
			Check(original.Length == latest.Length && original != latest, "edit changes pose without changing file size");
			stream.Unload(scene, key, false);
			let fromHeld = mode == 3 || mode == 5;
			if (fromHeld) stream.[Friend]mHeld[key] = new String(original);
			let load = new CellLoad(file, fromHeld ? stream.[Friend]mHeld[key] : null);
			Check(ReadFinished(load) && load.Text == original && !load.Failed, "real request captured original source");
			stream.[Friend]mLoading[key] = load;
			let source = scene.CreateGameObject("Change source"); source.Transient = true;
			source.AddComponent<StreamingSource>();
			stream.[Friend]mPrimed = true;
			let added = stream.CellsAdded; let removed = stream.CellsRemoved;
			stream.Update(scene);
			Check(stream.Loading && load.[Friend]mBatch != null && !load.[Friend]mBatch.IsDone && scene.FindById(id) == null,
				"real model adoption defers activation");
			// Showing the stand-in is not activation; comparisons start after it.
			let nextId = scene.NextId;
			switch (mode)
			{
			case 0: Write(file, latest);
			case 1: Check(File.Delete(file) case .Ok, "delete captured source");
			case 2: Write(file, scope $"{latest}format 3 0\n");
			case 3: stream.[Friend]mHeld[key].Set(latest);
			case 4: stream.[Friend]mHeld[key] = new String(latest);
			case 5:
				if (stream.[Friend]mHeld.GetAndRemove(key) case .Ok(let held)) delete held.value;
				Write(file, latest);
			}
			// Decode and adopt the real model; only then may completion compare sources.
			for (int attempt < 2000)
			{
				AssetLoader.Update();
				if (load.[Friend]mBatch.IsDone) break;
				System.Threading.Thread.Sleep(1);
			}
			Check(load.[Friend]mBatch.IsDone, "real model batch completed");
			stream.Update(scene);
			Check(!stream.Loading && !stream.Loaded.Contains(key) && scene.FindById(id) == null &&
				scene.Components<Rigidbody>(.. scope .()).IsEmpty && scene.NextId == nextId &&
				stream.CellsAdded == added && stream.CellsRemoved == removed,
				"changed source refuses stale activation without entities, bodies or bookkeeping changes");
			if (mode == 1) Check(!File.Exists(file), "rejection does not recreate deleted source");
			else Bytes(file, mode == 0 || mode == 5 ? latest : mode == 2 ? scope $"{latest}format 3 0\n" : original);
			if (mode == 3 || mode == 4)
				Check(stream.IsHeld(key) && stream.[Friend]mHeld[key] == latest, "rejection retains replacement held edits");
			else Check(!stream.IsHeld(key), "rejection does not manufacture held text");
			// Restore a readable source; a fresh normal request must get the edited pose.
			if (mode == 1 || mode == 2) Write(file, latest);
			for (int attempt < 2000)
			{
				stream.Update(scene);
				if (stream.Loaded.Contains(key)) break;
				System.Threading.Thread.Sleep(1);
			}
			Check(stream.Loaded.Contains(key) && scene.FindById(id)?.Transform.Position == Vector3(1,9,1) &&
				!stream.IsHeld(key) && scene.Components<Rigidbody>(.. scope .()).Count == 1 && stream.CellsAdded == added + 1,
				"fresh request activates latest identity, pose and body exactly once");
			stream.Update(scene);
			Check(stream.CellsAdded == added + 1 && scene.Components<Rigidbody>(.. scope .()).Count == 1,
				"source-change retry is idempotent");
			// Release the real model's cache entry while the asset statics are alive.
			Assets.Forget(meshPath);
		}
		Console.WriteLine(scope $"D3b source-changes RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
	}

	/// A real model the asset loader decodes on its own thread.
	static void WriteMesh(StringView file)
	{
		let edit = scope EditMesh();
		let a = edit.AddVertex(.Zero);
		let b = edit.AddVertex(.(1,0,0));
		let c = edit.AddVertex(.(0,1,0));
		edit.AddFace(a, b, c);
		let text = scope String();
		edit.Write(text);
		Write(file, text);
	}

	/// Current preview geometry of a cell: owned ModelMesh when it was projected, else
	/// the stand-in file a save baked.
	static void StandInVertices(Scene scene, WorldStreamer stream, int64 key, List<Vector3> into)
	{
		if (stream.[Friend]mStandIns.TryGetValue(key, let standInId))
		{
			let standIn = scene.FindById(standInId);
			if (standIn != null)
			{
				let model = standIn.GetComponent<ModelMesh>();
				if (model)
					for (let position in model.Edit.positions)
						into.Add(position);
			}
		}
		if (!into.IsEmpty) return;
		let text = scope String();
		File.ReadAllText(stream.StandInFile(key, .. scope .()), text).IgnoreError();
		let edit = scope EditMesh();
		if (!edit.Read(text)) return;
		for (let position in edit.positions)
			into.Add(position);
	}

	/// Waits for a CellLoad's read thread without joining it twice (its destructor
	/// joins once; a reused pthread id must not be joined again after a new batch
	/// started the asset threads).
	static bool ReadFinished(CellLoad load)
	{
		for (int attempt < 2000)
		{
			if (load.[Friend]mRead) return true;
			System.Threading.Thread.Sleep(1);
		}
		return false;
	}

	/// Advances streaming until the cell's background request has built its real
	/// asset batch but not had it adopted (so completion is genuinely pending).
	static bool PendingCellLoad(WorldStreamer stream, Scene scene, int64 key)
	{
		for (int attempt < 2000)
		{
			stream.Update(scene);
			if (stream.Loading && stream.[Friend]mLoading.TryGetValue(key, let load) && load.[Friend]mBatch != null)
				return !load.[Friend]mBatch.IsDone;
			System.Threading.Thread.Sleep(1);
		}
		return false;
	}

	/// Adopts the requested cell's real assets on the main thread, as the frame loop does.
	static bool AdoptPending(WorldStreamer stream, int64 key)
	{
		for (int attempt < 2000)
		{
			AssetLoader.Update();
			if (!stream.[Friend]mLoading.TryGetValue(key, let load) || load.[Friend]mBatch == null)
				return false;
			if (load.[Friend]mBatch.IsDone)
				return true;
			System.Threading.Thread.Sleep(1);
		}
		return false;
	}

	/// An always-loaded folder moves while its residents are offline. Their cell must be
	/// reassigned without activation, and a visible preview must follow the new pose at
	/// once, including a partially live cell.
	static void OfflineReassignment(StringView dir)
	{
		for (int mode < 3)
		{
			let scene = scope Scene();
			scene.Environment.streaming = true; scene.Environment.streamCellSize = 100;
			let folder = scene.CreateGameObject("Moved folder"); folder.IsFolder = true;
			folder.Transform.Position = .(10,2,10);
			let resident = scene.CreateGameObject("Reassigned resident", folder.Transform);
			resident.Transform.LocalPosition = .(2,3,2);
			resident.AddComponent<MeshRenderer>().mesh.Set("builtin:cube");
			resident.AddComponent<Rigidbody>();
			let residentId = resident.Id;
			let path = scope $"{dir}/reassign-{mode}.tscene";
			Check(SceneSerializer.SaveToFile(scene, path), "save reassignment fixture");
			let stream = WorldStreaming.Of(scene);
			let old = WorldStreamer.Key(0,0);
			let moved = WorldStreamer.Key(1,0);
			let oldCell = scope String(stream.CellFile(old, .. scope .()));
			let movedCell = scope String(stream.CellFile(moved, .. scope .()));
			Check(File.Exists(oldCell) && !File.Exists(movedCell), "fixture begins in one cell");
			stream.Unload(scene, old, mode != 1);
			Check(!stream.Loaded.Contains(old) && scene.FindById(residentId) == null, "resident is offline");
			Check(stream.IsHeld(old) == (mode != 1), "held or disk-only source");
			uint32 newcomerId = 0;
			if (mode == 2)
			{
				let newcomer = scene.CreateGameObject("Partial newcomer");
				newcomer.Transform.Position = .(2,3,1);
				newcomer.AddComponent<MeshRenderer>().mesh.Set("builtin:sphere");
				newcomerId = newcomer.Id;
			}
			stream.ShowAllStandIns(scene);
			Check(stream.HasStandIn(scene, old), "offline preview shown");
			let before = scope List<Vector3>();
			StandInVertices(scene, stream, old, before);
			Check(before.Count > 0, "preview has geometry");
			// The folder moves; nothing is activated and no file is written yet.
			folder.Transform.LocalPosition += .(100,0,0);
			stream.InvalidatePreviews(scene);
			Check(stream.HasStandIn(scene, old), "moved folder rebuilds the visible preview");
			let after = scope List<Vector3>();
			StandInVertices(scene, stream, old, after);
			Check(before.Count == after.Count && after.Count > 0, "preview topology retained");
			float delta = 0;
			for (int i < Math.Min(before.Count, after.Count))
				delta = Math.Max(delta, ((after[i] - before[i]) - .(100,0,0)).Length);
			Check(delta < 0.0001f, "preview follows the moved folder immediately");
			Check(scene.FindById(residentId) == null && scene.Components<Rigidbody>(.. scope .()).IsEmpty,
				"invalidation activates nothing");
			if (mode == 2) Check(scene.FindById(newcomerId) != null, "live part of a partial cell stays live");
			// Saving reassigns the offline residents between cell keys without activation.
			let addedCells = stream.CellsAdded; let removedCells = stream.CellsRemoved;
			Check(SceneSerializer.SaveToFile(scene, path), "save after folder movement");
			Check(stream.Cells.Contains(moved) && stream.Cells.Contains(old) == (mode == 2),
				"offline residents reassigned to the moved cell");
			Check(scene.FindById(residentId) == null && scene.Components<Rigidbody>(.. scope .()).IsEmpty &&
				stream.CellsAdded == addedCells && stream.CellsRemoved == removedCells, "reassignment activates nothing");
			Check(!stream.HasStandIn(scene, old), "old preview retired after save");
			if (mode == 2)
			{
				Check(stream.IsHeld(old) == false && stream.Loaded.Contains(old) && scene.FindById(newcomerId) != null,
					"partial cell keeps its live newcomer in place");
				let oldText = scope String(); File.ReadAllText(oldCell, oldText).IgnoreError();
				let movedText = scope String(); File.ReadAllText(movedCell, movedText).IgnoreError();
				Check(!oldText.Contains("Reassigned resident") && oldText.Contains("Partial newcomer") &&
					movedText.Contains("Reassigned resident") && !movedText.Contains("Partial newcomer"),
					"partial live and offline halves split into their current cells");
			}
			else
			{
				Check(!File.Exists(oldCell) && File.Exists(movedCell), "emptied source cell removed");
				Check(stream.Loaded.IsEmpty && !stream.IsHeld(old) && !stream.IsHeld(moved),
					"offline residents stay offline after reassignment");
				let movedText = scope String(); File.ReadAllText(movedCell, movedText).IgnoreError();
				Check(movedText.Contains("Reassigned resident"), "new cell holds the offline resident");
			}
			// The saved world opens with the residents in their new cell.
			let reopened = scope Scene();
			Check(SceneSerializer.LoadFromFile(reopened, path), "reopen reassigned world");
			let reloaded = WorldStreaming.Of(reopened);
			Check(reloaded.Cells.Contains(moved) && reloaded.Cells.Contains(old) == (mode == 2),
				"main document lists the reassigned cells");
			Check(reloaded.LoadNow(reopened, moved) && reopened.FindById(residentId)?.Transform.Position == Vector3(112,5,12) &&
				reopened.Components<Rigidbody>(.. scope .()).Count == 1, "reassigned cell activates at the moved pose once");
			Check(reopened.FindById(residentId)?.Transform.Parent?.GameObject.Id == folder.Id,
				"external parent identity retained");
			if (mode == 2)
				Check(reloaded.LoadNow(reopened, old) && reopened.FindById(newcomerId)?.Transform.Position == Vector3(2,3,1) &&
					reopened.Components<Rigidbody>(.. scope .()).Count == 1,
					"live cell opens with its newcomer and no duplicate resident");
		}
		Console.WriteLine(scope $"D3b offline-reassignment RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
	}

	/// A real model keeps a background completion pending. A save that publishes new cell
	/// text and an external writer changing the source in that window must never be
	/// consumed by the stale request.
	static void SourceRaces(StringView dir)
	{
		// A save merges a live newcomer into a cell whose request waits for a real model.
		{
			let scene = scope Scene();
			scene.Environment.streaming = true; scene.Environment.streamCellSize = 100;
			scene.Environment.streamLoadRadius = 40; scene.Environment.floatingOrigin = 0;
			let resident = scene.CreateGameObject("Save-race resident");
			resident.Transform.Position = .(1,2,1); resident.AddComponent<Rigidbody>();
			resident.AddComponent<MeshRenderer>().mesh.Set("builtin:cube");
			let id = resident.Id;
			let path = scope $"{dir}/race-save.tscene";
			Check(SceneSerializer.SaveToFile(scene, path), "save concurrent-save fixture");
			let stream = WorldStreaming.Of(scene); let key = WorldStreamer.Key(0,0);
			let file = scope String(stream.CellFile(key, .. scope .()));
			let meshPath = scope $"{dir}/race-save.tmesh"; WriteMesh(meshPath);
			let original = scope String(); File.ReadAllText(file, original).IgnoreError();
			original.Replace("builtin:cube", meshPath);
			Write(file, original);
			stream.Unload(scene, key, false);
			let source = scene.CreateGameObject("Save-race source"); source.Transient = true;
			source.AddComponent<StreamingSource>();
			stream.[Friend]mPrimed = true;
			Check(PendingCellLoad(stream, scene, key), "waiting request holds an undecoded model");
			// Created only now: a far live unit would be unloaded by the same Update.
			let mover = scene.CreateGameObject("Save-race mover");
			mover.Transform.Position = .(2,3,1);
			mover.AddComponent<Rigidbody>();
			Check(SceneSerializer.SaveToFile(scene, path), "concurrent save publishes the waiting cell");
			Check(!stream.Loading && scene.FindById(id) == null, "save cancels the waiting request without activation");
			Check(stream.IsHeld(key) && !stream.Loaded.Contains(key) && scene.FindById(mover.Id) == mover,
				"save keeps the partial live/offline composition");
			let added = stream.CellsAdded;
			for (int attempt < 2000)
			{
				stream.Update(scene);
				AssetLoader.Update();
				if (stream.Loaded.Contains(key)) break;
				System.Threading.Thread.Sleep(1);
			}
			Check(stream.Loaded.Contains(key) && scene.FindById(id)?.Transform.Position == Vector3(1,2,1) &&
				scene.FindById(mover.Id) == mover && scene.Components<Rigidbody>(.. scope .()).Count == 2 &&
				!stream.IsHeld(key) && stream.CellsAdded == added + 1, "fresh request loads the merged cell exactly once");
			Assets.Forget(meshPath);
		}
		// An external writer changes the source while a real model decodes.
		{
			let scene = scope Scene();
			scene.Environment.streaming = true; scene.Environment.streamCellSize = 100;
			scene.Environment.streamLoadRadius = 40; scene.Environment.floatingOrigin = 0;
			let resident = scene.CreateGameObject("Writer-race resident");
			resident.Transform.Position = .(1,2,1); resident.AddComponent<Rigidbody>();
			resident.AddComponent<MeshRenderer>().mesh.Set("builtin:cube");
			let id = resident.Id;
			let path = scope $"{dir}/race-writer.tscene";
			Check(SceneSerializer.SaveToFile(scene, path), "save writer-race fixture");
			let meshPath = scope $"{dir}/race-writer.tmesh"; WriteMesh(meshPath);
			let stream = WorldStreaming.Of(scene); let key = WorldStreamer.Key(0,0);
			let file = scope String(stream.CellFile(key, .. scope .()));
			let units = scope List<GameObject>(); units.Add(resident);
			resident.Transform.Position = .(1,9,1);
			let stale = scope String("cell 0 0\n"); SceneSerializer.SaveObjects(units, stale);
			stale.Replace("builtin:cube", meshPath);
			resident.Transform.Position = .(1,5,1);
			let latest = scope String("cell 0 0\n"); SceneSerializer.SaveObjects(units, latest);
			latest.Replace("builtin:cube", meshPath);
			resident.Transform.Position = .(1,2,1);
			stream.Unload(scene, key, false);
			Write(file, stale);
			let load = new CellLoad(file, null);
			Check(ReadFinished(load) && load.Text == stale && !load.Failed, "request captured the real model source");
			stream.[Friend]mLoading[key] = load;
			let source = scene.CreateGameObject("Writer-race source"); source.Transient = true;
			source.AddComponent<StreamingSource>();
			stream.[Friend]mPrimed = true;
			stream.Update(scene);
			Check(load.[Friend]mBatch != null && !load.[Friend]mBatch.IsDone && scene.FindById(id) == null,
				"real model decode holds completion");
			let writer = new System.Threading.Thread(new () =>
				{
					let deadline = Internal.GetTickCountMicro() + 150000;
					while (Internal.GetTickCountMicro() < deadline)
					{
						File.WriteAllText(file, latest).IgnoreError();
						System.Threading.Thread.Sleep(0);
						File.WriteAllText(file, stale).IgnoreError();
					}
				});
			writer.Start(false);
			Check(AdoptPending(stream, key), "model adoption completes");
			writer.Join();
			delete writer;
			Write(file, latest);
			let added = stream.CellsAdded; let removed = stream.CellsRemoved; let nextId = scene.NextId;
			stream.Update(scene);
			Check(!stream.Loading && !stream.Loaded.Contains(key) && scene.FindById(id) == null &&
				scene.Components<Rigidbody>(.. scope .()).IsEmpty && stream.CellsAdded == added &&
				stream.CellsRemoved == removed && scene.NextId == nextId,
				"external writer's captured source never activates");
			Bytes(file, latest);
			for (int attempt < 2000)
			{
				stream.Update(scene);
				if (stream.Loaded.Contains(key)) break;
				System.Threading.Thread.Sleep(1);
			}
			Check(stream.Loaded.Contains(key) && scene.FindById(id)?.Transform.Position == Vector3(1,5,1) &&
				scene.Components<Rigidbody>(.. scope .()).Count == 1 && stream.CellsAdded == added + 1,
				"fresh request activates the writer's latest source exactly once");
			Assets.Forget(meshPath);
		}
		Console.WriteLine(scope $"D3b source-races RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
	}

	static void NoTransactionFiles(StringView mainPath, StringView what)
	{
		let journal = scope String(); WorldSaveTransaction.JournalPath(mainPath, journal);
		Check(!File.Exists(journal), scope $"no journal remains: {what}");
		let parent = scope String(); Path.GetDirectoryPath(mainPath, parent).IgnoreError();
		let prefix = scope String(); Path.GetFileName(mainPath, prefix); prefix.Append(".tallow-save-backup-");
		let search = scope String(); search.Set(parent.IsEmpty ? "." : parent);
		for (let entry in Directory.Enumerate(search))
		{
			let name = scope String(); entry.GetFileName(name);
			Check(!name.StartsWith(prefix), scope $"no backup folder remains: {what}");
		}
	}

	static void Transactions(StringView dir)
	{
		let scene = scope Scene();
		scene.Environment.streaming = true;
		scene.Environment.streamCellSize = 10;
		let first = scene.CreateGameObject("Tx first"); first.Transform.Position = .(1,2,1);
		let second = scene.CreateGameObject("Tx second"); second.Transform.Position = .(21,3,-19);
		let path = scope $"{dir}/tx-world.tscene";
		Check(SceneSerializer.SaveToFile(scene, path), "transaction creates a two-cell world");
		let streamer = WorldStreaming.Of(scene);
		let key = WorldStreamer.Key(0,0);
		let other = WorldStreamer.Key(2,-2);
		let folder = scope String(streamer.Folder);
		let cell = scope String(streamer.CellFile(key, .. scope .()));
		let peer = scope String(streamer.CellFile(other, .. scope .()));
		let standIn = scope String(streamer.StandInFile(key, .. scope .()));
		let originalMain = scope String(); File.ReadAllText(path, originalMain, true).IgnoreError();
		let originalCell = scope String(); File.ReadAllText(cell, originalCell, true).IgnoreError();
		let originalPeer = scope String(); File.ReadAllText(peer, originalPeer, true).IgnoreError();
		let originalStandIn = scope String(); File.ReadAllText(standIn, originalStandIn, true).IgnoreError();
		NoTransactionFiles(path, "successful save");

		// An interrupted save before the commit marker: every destination is restored from
		// the retained backups, including documents the interrupted save had already replaced.
		let backupA = scope $"{path}.tallow-save-backup-recover-a";
		Check(Directory.CreateDirectory(backupA) case .Ok, "create interrupted-save backups");
		Check(File.Copy(path, scope $"{backupA}/0", true) case .Ok, "retain interrupted main document");
		Check(File.Copy(cell, scope $"{backupA}/1", true) case .Ok, "retain interrupted first cell");
		Check(File.Copy(peer, scope $"{backupA}/2", true) case .Ok, "retain interrupted second cell");
		let journalA = scope String(); WorldSaveTransaction.JournalPath(path, journalA);
		let textA = scope String();
		textA.AppendF("tallow-save-journal 1\nstate prepared\nfolder {}\nhadfolder 1\nbackup {}\n", folder, backupA);
		textA.AppendF("item 1 {}\nitem 1 {}\nitem 1 {}\n", path, cell, peer);
		Write(journalA, textA);
		Write(path, "uncommitted main");
		Write(cell, "uncommitted first cell");
		File.Delete(peer).IgnoreError();
		Check(WorldSaveTransaction.Recover(path), "recovery rolls an interrupted save back");
		Bytes(path, originalMain);
		Bytes(cell, originalCell);
		Bytes(peer, originalPeer);
		Check(!Directory.Exists(backupA), "recovery removes rolled-back backups");
		NoTransactionFiles(path, "after rollback recovery");
		let reopened = scope Scene();
		Check(SceneSerializer.LoadFromFile(reopened, path) && WorldStreaming.Of(reopened).LoadNow(reopened, key),
			"rolled-back world still opens");

		// An interrupted save after the commit marker keeps the published documents and
		// only discards the retained backups.
		let backupB = scope $"{path}.tallow-save-backup-recover-b";
		Check(Directory.CreateDirectory(backupB) case .Ok, "create committed-save backups");
		Check(File.Copy(cell, scope $"{backupB}/0", true) case .Ok, "retain committed-save original");
		let textB = scope String();
		textB.AppendF("tallow-save-journal 1\nstate committed\nfolder {}\nhadfolder 1\nbackup {}\n", folder, backupB);
		textB.AppendF("item 1 {}\n", cell);
		Write(journalA, textB);
		Write(cell, originalCell);
		Check(WorldSaveTransaction.Recover(path), "recovery completes a committed save");
		Bytes(cell, originalCell);
		Check(!Directory.Exists(backupB), "committed recovery discards backups");
		NoTransactionFiles(path, "after committed recovery");

		// A missing backup cannot silently corrupt the world: recovery reports failure and
		// retains the journal and backup for a later retry.
		let backupC = scope $"{path}.tallow-save-backup-recover-c";
		Check(Directory.CreateDirectory(backupC) case .Ok, "create incomplete backups");
		let textC = scope String();
		textC.AppendF("tallow-save-journal 1\nstate prepared\nfolder {}\nhadfolder 1\nbackup {}\n", folder, backupC);
		textC.AppendF("item 1 {}\n", cell);
		Write(journalA, textC);
		Write(cell, "newer cell bytes");
		Check(!WorldSaveTransaction.Recover(path), "incomplete recovery reports failure");
		Check(File.Exists(journalA) && Directory.Exists(backupC), "failed recovery retains its journal and backup");
		Write(cell, originalCell);
		File.Delete(journalA).IgnoreError();
		Directory.DelTree(backupC).IgnoreError();

		// Backups left before a journal was published are orphans and are cleaned.
		let orphan = scope $"{path}.tallow-save-backup-orphan";
		Check(Directory.CreateDirectory(orphan) case .Ok, "create orphan backup");
		Check(WorldSaveTransaction.Recover(path), "recovery cleans orphan backups");
		Check(!Directory.Exists(orphan), "orphan backup removed");

		// A real Save As that fails at the final main rename restores every destination the
		// save already changed, including the destination folder's previous documents.
		let failed = scope $"{dir}/tx-failed.tscene";
		let failedFolder = scope $"{dir}/tx-failed.cells";
		Check(Directory.CreateDirectory(failedFolder) case .Ok, "create failed-save destination folder");
		let stale = scope $"{failedFolder}/2_-2.tcell";
		Write(stale, "stale destination cell");
		let staleStandIn = scope $"{failedFolder}/0_0.standin.tmesh";
		Write(staleStandIn, "stale destination stand-in");
		Check(Directory.CreateDirectory(failed) case .Ok, "block the final main replacement");
		Check(!SceneSerializer.SaveToFile(scene, failed), "failed Save As reports refusal");
		Bytes(stale, "stale destination cell");
		Bytes(staleStandIn, "stale destination stand-in");
		Check(!File.Exists(scope $"{failedFolder}/0_0.tcell") && !File.Exists(scope $"{failedFolder}/2_-2.standin.tmesh"),
			"failed Save As removes documents it created");
		Bytes(path, originalMain);
		Bytes(cell, originalCell);
		NoTransactionFiles(failed, "failed Save As");
		Check(scene.Path == path && streamer.Folder == folder, "failed Save As retains source bookkeeping");
		Directory.Delete(failed).IgnoreError();
		let retry = scope $"{dir}/tx-retry.tscene";
		Check(SceneSerializer.SaveToFile(scene, retry), "retry after rollback publishes the world");
		let retryFolder = scope $"{dir}/tx-retry.cells";
		let retryReopen = scope Scene();
		Check(SceneSerializer.LoadFromFile(retryReopen, retry) &&
			WorldStreaming.Of(retryReopen).LoadNow(retryReopen, key) &&
			WorldStreaming.Of(retryReopen).LoadNow(retryReopen, other), "retried world opens both cells");
		NoTransactionFiles(retry, "retried save");
		Check(Directory.Exists(retryFolder) && File.Exists(scope $"{retryFolder}/0_0.tcell") &&
			File.Exists(scope $"{retryFolder}/2_-2.tcell"), "retried save wrote every cell");
		Console.WriteLine(scope $"D3b world-save-transaction RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
	}

	public static int Run()
	{
		sFailed = 0;
		let dir = scope $"{Path.GetTempPath(.. scope .())}tallow-d3b-world-preflight-{(uint32)Internal.GetTickCountMicro()}";
		Check(Directory.CreateDirectory(dir) case .Ok, "create isolated test directory");
		defer Directory.DelTree(dir);
		Saves(dir);
		IOFailures(dir);
		HeldStandIns(dir);
		FloatingOrigin(dir);
		HeldFolders(dir);
		UnloadedStandIns(dir);
		CellHierarchy(dir);
		OfflineMerges(dir);
		PartialTransitions(dir);
		RangeWithdrawal(dir);
		SourceChanges(dir);
		OfflineReassignment(dir);
		SourceRaces(dir);
		Transactions(dir);
		Console.WriteLine(scope $"D3b world-save-preflight RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
