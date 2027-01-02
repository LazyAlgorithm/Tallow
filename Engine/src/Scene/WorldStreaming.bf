using System;
using System.Collections;
using System.IO;
using System.Threading;

namespace Tallow;

/// What a streamed world loads round (tallowengine.com/docs/world-streaming): put one on the player (on a server every player's
/// object has one, so the world is loaded round each of them), a vehicle or a camera. With none in the scene, the
/// world streams round the scene's cameras.
///
/// A handle (ComponentHandle) holding only data: the streamer finds the sources with a query.
[Component, HandleFields]
struct StreamingSource : ComponentHandle<StreamingSourceData>
{
}

/// A Streaming Source's settings, in its entity.
[Component, HandleData]
struct StreamingSourceData
{
	/// Added to the scene's Load Radius for this source: a fast vehicle may want more of the world ahead of it.
	public float extraRadius = 0;

	public this() { }
}

/// World streaming (tallowengine.com/docs/world-streaming): one large scene, saved as a grid of cells that load and unload round
/// the players with no code.
static class WorldStreaming
{
	/// The scene's streaming state (made the first time it is asked for).
	public static WorldStreamer Of(Scene scene)
	{
		if (scene.Streamer == null)
			scene.Streamer = new .();
		return scene.Streamer;
	}

	/// Called once a frame while the game runs (SceneManager.Update).
	public static void Update(Scene scene)
	{
		if (scene != null && scene.IsPlaying && scene.Environment.streaming && scene.Streamer != null)
			scene.Streamer.Update(scene);
	}
}

/// A streamed world's cells: which there are, which are loaded, and the loads under way. Each scene has one
/// (WorldStreaming.Of).
class WorldStreamer
{
	/// A cell's place in the grid as one number.
	public static int64 Key(int32 x, int32 z) => ((int64)x << 32) | (int64)(uint32)z;
	public static int32 KeyX(int64 key) => (int32)(key >> 32);
	public static int32 KeyZ(int64 key) => (int32)(uint32)(key & 0xFFFFFFFF);

	/// Most cell files read at once.
	const int MaxLoading = 4;
	/// Stand-ins are cut down to about this many triangles a cell.
	const int StandInTriangles = 4000;

	String mFolder = new .() ~ delete _;
	HashSet<int64> mCells = new .() ~ delete _;
	HashSet<int64> mLoaded = new .() ~ delete _;
	/// Offline objects held as text: editor edits, or the offline portion of a partially populated cell.
	Dictionary<int64, String> mHeld = new .() ~ DeleteDictionaryAndValues!(_);
	Dictionary<int64, CellLoad> mLoading = new .() ~ DeleteDictionaryAndValues!(_);
	/// The stand-in object shown for each cell that is not loaded, by id (the scene may have been reloaded since).
	Dictionary<int64, uint32> mStandIns = new .() ~ delete _;
	/// Cells whose stand-in geometry was baked through a folder pose that has since
	/// changed: shown from authoritative text until the next save regenerates the files.
	HashSet<int64> mStalePreviews = new .() ~ delete _;
	bool mPrimed;

	/// The floating origin's offset: a position in the scene plus Origin is where it is in the world as saved.
	public Vector3 Origin;
	/// Cells added and taken out since the world was opened (for tests and the Profiler).
	public int CellsAdded, CellsRemoved;

	/// Every cell the world has.
	public HashSet<int64> Cells => mCells;
	/// The cells whose objects are in the scene.
	public HashSet<int64> Loaded => mLoaded;
	/// True while cells are being read.
	public bool Loading => mLoading.Count > 0;
	/// The folder of cell files: "<scene>.cells" beside the scene file.
	public StringView Folder => mFolder;

	public bool IsHeld(int64 key) => mHeld.ContainsKey(key);

	public static void FolderFor(StringView scenePath, String outFolder)
	{
		outFolder.Append(scenePath);
		if (outFolder.EndsWith(".tscene"))
			outFolder.RemoveFromEnd(7);
		outFolder.Append(".cells");
	}

	public void CellFile(int64 key, String outPath) => outPath.AppendF("{}/{}_{}.tcell", mFolder, KeyX(key), KeyZ(key));
	public void StandInFile(int64 key, String outPath) => outPath.AppendF("{}/{}_{}.standin.tmesh", mFolder, KeyX(key), KeyZ(key));

	// ---- cells and what is in them ----

	/// The cell a position in the scene is in.
	public int64 CellOf(Scene scene, Vector3 position)
	{
		let size = scene.Environment.streamCellSize;
		return Key((int32)Math.Floor((position.x + Origin.x) / size), (int32)Math.Floor((position.z + Origin.z) / size));
	}

	/// How far a position in the scene is from a cell, across the ground (0 inside it).
	public float Distance(Scene scene, int64 key, Vector3 position)
	{
		let size = scene.Environment.streamCellSize;
		let x = position.x + Origin.x;
		let z = position.z + Origin.z;
		let minX = KeyX(key) * size;
		let minZ = KeyZ(key) * size;
		let dx = Math.Max(Math.Max(minX - x, x - (minX + size)), 0);
		let dz = Math.Max(Math.Max(minZ - z, z - (minZ + size)), 0);
		return Math.Sqrt(dx * dx + dz * dz);
	}

	/// Whether an object (with its children) comes and goes with its cell. Folders stay (their contents stream);
	/// cameras, directional lights, voxel terrain (which streams by itself), spawn points, the network session, networked
	/// objects and streaming sources stay loaded, as does anything marked Always Loaded.
	public static bool Streams(GameObject unit)
	{
		if (unit.AlwaysLoaded || unit.IsFolder)
			return false;
		bool Keeps(GameObject gameObject)
		{
			let light = gameObject.GetComponent<Light>();
			if ((light && light.type == .Directional) || gameObject.HasComponent<Camera>() || gameObject.HasComponent<SpawnPoint>() || gameObject.HasComponent<StreamingSource>() || gameObject.HasComponent<NetworkIdentity>())
				return true;
			for (let component in gameObject.Components)
			{
				if (component is VoxelTerrain || component is NetworkSession)
					return true;
			}
			for (let child in gameObject.Transform.Children)
			{
				if (Keeps(child.GameObject))
					return true;
			}
			return false;
		}
		return !Keeps(unit);
	}

	/// The objects that stream, each with its children: those at the top of the scene or of folders.
	public static void Units(Scene scene, List<GameObject> units)
	{
		void Walk(GameObject gameObject)
		{
			if (gameObject.Transient || gameObject.IsDestroyed)
				return;
			if (gameObject.IsFolder)
			{
				for (let child in gameObject.Transform.Children)
					Walk(child.GameObject);
				return;
			}
			if (Streams(gameObject))
				units.Add(gameObject);
		}
		for (let root in scene.Roots)
			Walk(root);
	}

	/// The streaming objects now in a cell.
	public void UnitsIn(Scene scene, int64 key, List<GameObject> units)
	{
		let all = scope List<GameObject>();
		Units(scene, all);
		for (let unit in all)
		{
			if (CellOf(scene, unit.Transform.Position) == key)
				units.Add(unit);
		}
	}

	// ---- opening and saving ----

	/// After a streamed scene file was loaded: reads its list of cells. Nothing is loaded yet.
	public void Open(Scene scene, StringView path, StringView text)
	{
		Reset();
		FolderFor(path, mFolder);
		for (var line in text.Split('\n'))
		{
			line.Trim();
			if (line.StartsWith("streamcell "))
			{
				var parts = line.Split(' ');
				parts.GetNext();
				let x = SceneSerializer.ParseInt(parts.GetNext().GetValueOrDefault());
				let z = SceneSerializer.ParseInt(parts.GetNext().GetValueOrDefault());
				mCells.Add(Key(x, z));
			}
			else if (line.StartsWith("nextid "))
				scene.NextId = (uint32)SceneSerializer.ParseInt(line.Substring(7));
		}
	}

	void Reset()
	{
		mCells.Clear();
		mLoaded.Clear();
		for (let text in mHeld.Values)
			delete text;
		mHeld.Clear();
		for (let load in mLoading.Values)
			delete load;
		mLoading.Clear();
		mStandIns.Clear();
		mStalePreviews.Clear();
		mFolder.Clear();
		Origin = .Zero;
		mPrimed = false;
		CellsAdded = CellsRemoved = 0;
		ForgetEvents();
	}

	/// Preflight of the whole save footprint before callbacks, cell loads or writes. Also
	/// completes or rolls back an interrupted transaction for this destination first.
	/// Main-document preflight alone cannot protect newer cell formats during Save/Save As.
	public bool CanSave(Scene scene, StringView path)
	{
		if (path.Contains('\0'))
		{
			Log.Error("Streamed world save refused: the path contains an embedded NUL.");
			return false;
		}
		if (!WorldSaveTransaction.Recover(path)) return false;
		let folder = FolderFor(path, .. scope .());
		let keys = scope HashSet<int64>();
		for (let key in mCells) keys.Add(key);
		for (let key in mLoaded) keys.Add(key);
		for (let (key, held) in mHeld)
		{
			if (!SceneSerializer.CanLoadCell(scene, held)) return false;
			keys.Add(key);
		}
		let units = scope List<GameObject>();
		Units(scene, units);
		for (let unit in units) keys.Add(CellOf(scene, unit.Transform.Position));
		for (let key in keys)
		{
			// An unloaded cell is authoritative on disk. Require a readable, supported
			// source even when Save As would otherwise just copy its bytes.
			if (mCells.Contains(key) && !mLoaded.Contains(key) && !mHeld.ContainsKey(key))
			{
				let source = CellFile(key, .. scope .());
				let text = scope String();
				if (AssetPack.ReadAllText(source, text) case .Err)
				{
					Log.Error(scope $"Streamed world save refused: could not read required cell {source}.");
					return false;
				}
				if (!SceneSerializer.CanLoadCell(scene, text)) return false;
			}
			// Protect loaded/held replacements, copies and deletions of emptied cells.
			let destination = scope $"{folder}/{KeyX(key)}_{KeyZ(key)}.tcell";
			if (Directory.Exists(destination) || !SceneFormat.CanOverwrite(destination))
			{
				Log.Error(scope $"Streamed world save refused: could not accept cell destination {destination}.");
				return false;
			}
		}
		return true;
	}

	/// Writes the world: into text the scene's settings, what is always loaded and the list of cells; and each cell
	/// whose objects are loaded (or held) into its own file, with its stand-in. Cells not loaded are left as they are
	/// on disk (copied, if the world is saved under a new name); their stand-ins are regenerated.
	/// Every written or removed destination is backed up first; a failure restores all of them, and an interrupted
	/// save rolls back (or completes, if committed) on the next preflight/open.
	public bool SaveWorld(Scene scene, StringView path, String text)
	{
		if (!CanSave(scene, path)) return false;
		let folder = FolderFor(path, .. scope .());
		let units = scope List<GameObject>();
		Units(scene, units);
		let groups = new Dictionary<int64, List<GameObject>>();
		defer
		{
			DeleteDictionaryAndValues!(groups);
		}
		let skip = scope HashSet<GameObject>();
		for (let unit in units)
		{
			let key = CellOf(scene, unit.Transform.Position);
			if (!groups.TryGetValue(key, var list))
				groups[key] = list = new .();
			list.Add(unit);
			skip.Add(unit);
		}

		// Freeze all authoritative text before any destination IO. Merging through
		// LoadNow would activate scripts/bodies and consume held edits on a failed save.
		// Offline documents are also regrouped by the cell each unit now occupies through
		// moved always-loaded folders; that projection never activates anything.
		let offline = new Dictionary<int64, String>();
		let write = new HashSet<int64>();
		defer { DeleteDictionaryAndValues!(offline); delete write; }
		let offlineKeys = scope HashSet<int64>();
		for (let key in mCells) offlineKeys.Add(key);
		for (let key in mHeld.Keys) offlineKeys.Add(key);
		for (let key in offlineKeys)
		{
			// A loaded cell's objects are in the scene, not in an offline source.
			if (mLoaded.Contains(key)) continue;
			let fromHeld = mHeld.ContainsKey(key);
			let sourceText = scope String();
			if (fromHeld) sourceText.Set(mHeld[key]);
			else if (AssetPack.ReadAllText(CellFile(key, .. scope .()), sourceText) case .Err)
			{
				Log.Error("Streamed world save failed: could not prepare an offline cell.");
				return false;
			}
			if (!SceneSerializer.CanLoadCell(scene, sourceText)) return false;
			let parts = new Dictionary<int64, String>();
			if (!ReassignOffline(scene, key, sourceText, parts))
			{
				DeleteDictionaryAndValues!(parts);
				return false;
			}
			for (let (newKey, part) in parts)
			{
				if (!offline.TryGetValue(newKey, var destination)) offline[newKey] = destination = new String();
				if (!AppendCellText(destination, part))
				{
					DeleteDictionaryAndValues!(parts);
					return false;
				}
				// Unchanged in-place disk sources are not rewritten. A held source,
				// Save As and any reassigned or live-merged destination are.
				if (newKey != key || fromHeld || folder != mFolder || groups.ContainsKey(newKey))
					write.Add(newKey);
			}
			DeleteDictionaryAndValues!(parts);
		}
		// A live-only cell whose offline residents moved away is still rewritten.
		for (let key in groups.Keys) write.Add(key);

		// The complete per-cell text: offline residents plus the live units now in it.
		let prepared = new Dictionary<int64, String>();
		defer { DeleteDictionaryAndValues!(prepared); }
		let cells = scope HashSet<int64>();
		let contentKeys = scope HashSet<int64>();
		for (let key in groups.Keys) contentKeys.Add(key);
		for (let key in offline.Keys) contentKeys.Add(key);
		for (let key in contentKeys)
		{
			let cellText = new String();
			prepared[key] = cellText;
			if (offline.TryGetValue(key, let fragment)) cellText.Set(fragment);
			if (groups.TryGetValue(key, let list))
			{
				let liveText = scope String();
				liveText.AppendF("cell {} {}\n", KeyX(key), KeyZ(key));
				SceneSerializer.SaveObjects(list, liveText, Origin);
				if (!AppendCellText(cellText, liveText)) return false;
			}
			if (cellText.IsEmpty)
			{
				prepared.Remove(key);
				delete cellText;
				continue;
			}
			cells.Add(key);
		}

		// Cells whose content moved away (or whose live units left) go.
		let emptied = scope List<int64>();
		let known = scope HashSet<int64>();
		for (let key in mCells) known.Add(key);
		for (let key in mHeld.Keys) known.Add(key);
		for (let key in mLoaded) known.Add(key);
		for (let key in known)
			if (!prepared.ContainsKey(key)) emptied.Add(key);
		// Reassigned destinations may be files this world does not know about yet.
		for (let key in write)
		{
			let destination = scope $"{folder}/{KeyX(key)}_{KeyZ(key)}.tcell";
			if (Directory.Exists(destination) || !SceneFormat.CanOverwrite(destination))
			{
				Log.Error(scope $"Streamed world save refused: could not accept cell destination {destination}.");
				return false;
			}
		}

		// The main document is immutable too: build it before the transaction starts.
		SceneSerializer.SaveExcept(scene, skip, text, Origin);
		text.AppendF("nextid {}\n", scene.NextId);
		for (let key in cells)
			text.AppendF("streamcell {} {}\n", KeyX(key), KeyZ(key));

		if (File.Exists(folder))
		{
			Log.Error(scope $"Streamed world save failed: could not create cell folder {folder}.");
			return false;
		}
		// Activate the project's data revision for every document this save writes
		// before any destination changes; a failed transaction restores the floor.
		uint32 revision = SceneFormat.DataRevision(text);
		for (let (key, cellText) in prepared)
		{
			let cellRevision = SceneFormat.DataRevision(cellText);
			if (cellRevision > revision) revision = cellRevision;
		}
		let activationError = scope String();
		uint32 previous = 0;
		if (!ProjectMetadata.Activate(revision, out previous, activationError))
		{
			Log.Error(activationError);
			return false;
		}
		// Every destination this save can change is retained before the first write.
		let tx = new WorldSaveTransaction(path, folder);
		tx.Add(path);
		for (let (key, cellText) in prepared)
		{
			// Unchanged disk-only sources are not written for an in-place save.
			if (write.Contains(key))
				tx.Add(scope $"{folder}/{KeyX(key)}_{KeyZ(key)}.tcell");
			tx.Add(scope $"{folder}/{KeyX(key)}_{KeyZ(key)}.standin.tmesh");
		}
		for (let key in emptied)
		{
			tx.Add(scope $"{folder}/{KeyX(key)}_{KeyZ(key)}.tcell");
			tx.Add(scope $"{folder}/{KeyX(key)}_{KeyZ(key)}.standin.tmesh");
		}
		bool published = false;
		defer
		{
			if (!published)
			{
				let rollbackError = scope String();
				if (!ProjectMetadata.Restore(previous, rollbackError)) Log.Error(rollbackError);
				tx.Rollback();
			}
			delete tx;
		}

		if (!tx.Begin()) return false;

		if (Directory.CreateDirectory(folder) case .Err)
		{
			Log.Error(scope $"Streamed world save failed: could not create cell folder {folder}.");
			return false;
		}
		for (let (key, cellText) in prepared)
		{
			// Unchanged disk-only sources need not be writable for an in-place save.
			if (write.Contains(key))
				if (!SceneDocumentFile.Write(scope $"{folder}/{KeyX(key)}_{KeyZ(key)}.tcell", cellText)) return false;
			let standIn = scope $"{folder}/{KeyX(key)}_{KeyZ(key)}.standin.tmesh";
			if (groups.TryGetValue(key, let list) && !offline.ContainsKey(key))
			{
				if (!WriteStandIn(standIn, list, Origin)) return false;
			}
			else if (!WriteProjectedStandIn(scene, standIn, cellText)) return false;
		}
		for (let key in emptied)
		{
			if (!DeleteDocument(scope $"{folder}/{KeyX(key)}_{KeyZ(key)}.tcell") ||
				!DeleteDocument(scope $"{folder}/{KeyX(key)}_{KeyZ(key)}.standin.tmesh")) return false;
		}
		if (!SceneDocumentFile.Write(path, text)) return false;
		if (!tx.Commit()) return false;
		published = true;

		// No fallible IO after publishing the main document. Failed writes retain held
		// text and the old source folder so a retry can still locate unloaded cells.
		for (let key in mCells) HideStandIn(scene, key);
		mFolder.Set(folder);
		mLoaded.Clear();
		for (let key in groups.Keys)
			if (!offline.ContainsKey(key)) mLoaded.Add(key);
		for (let held in mHeld.Values) delete held;
		mHeld.Clear();
		// Only a partial cell keeps its offline residents after publication; the
		// disk documents of the others are authoritative again.
		for (let (key, fragment) in offline)
			if (groups.ContainsKey(key))
				mHeld[key] = new String(fragment);
		// A pending read captured text that publication superseded or removed.
		for (let key in write)
			if (mLoading.GetAndRemove(key) case .Ok(let pending)) delete pending.value;
		for (let key in emptied)
			if (mLoading.GetAndRemove(key) case .Ok(let pending)) delete pending.value;
		mCells.Clear();
		for (let key in cells) mCells.Add(key);
		mStalePreviews.Clear();
		return true;
	}

	/// Regroups one offline cell document by the cell each of its units now occupies,
	/// projecting external always-loaded folder ancestors without activating anything.
	/// A document without external parents cannot move through a folder, and text the
	/// projection cannot reach keeps its own cell; both keep their exact source text.
	bool ReassignOffline(Scene scene, int64 sourceKey, StringView text, Dictionary<int64, String> parts)
	{
		if (!SceneFormat.Accept(text, var major)) return false;
		let tokens = scope List<StringView>();
		let storage = scope List<String>();
		defer { for (let value in storage) delete value; }
		let blocks = new Dictionary<uint32, String>();
		defer { DeleteDictionaryAndValues!(blocks); }
		let order = scope List<uint32>();
		let parents = scope Dictionary<uint32, uint32>();
		let declared = scope HashSet<uint32>();
		uint32 current = 0;
		bool inObjects = false;
		for (let rawLine in text.Split('\n'))
		{
			tokens.Clear();
			SceneSerializer.Tokenize(rawLine, tokens, storage);
			if (tokens.Count > 0 && tokens[0] == "object")
			{
				if (tokens.Count < 4) return false;
				uint32 id = 0, parent = 0;
				if (uint32.Parse(tokens[1]) case .Ok(let parsedId)) id = parsedId;
				else return false;
				if (id == 0) return false;
				if (uint32.Parse(tokens[3]) case .Ok(let parsedParent)) parent = parsedParent;
				else return false;
				if (blocks.ContainsKey(id)) return false;
				let block = new String();
				blocks[id] = block;
				order.Add(id);
				parents[id] = parent;
				declared.Add(id);
				block.Append(rawLine);
				block.Append('\n');
				current = id;
				inObjects = true;
			}
			// Lines before the first object (format and cell headers) are rebuilt per
			// destination, so they are not copied into a unit block.
			else if (inObjects)
			{
				blocks[current].Append(rawLine);
				blocks[current].Append('\n');
			}
		}
		bool external = false;
		for (let parent in parents.Values)
			if (parent != 0 && !declared.Contains(parent)) external = true;
		if (!external)
		{
			parts[sourceKey] = new String(text);
			return true;
		}
		// Cell roots use canonical world coordinates, independent of Origin; the
		// copied folders carry the same canonical pose the save projects through.
		let snapshot = scope Scene();
		CopyStandInFolders(scene, snapshot);
		if (!SceneSerializer.CanLoadCell(snapshot, text) || !SceneSerializer.LoadStandInObjects(snapshot, text)) return false;
		let units = scope List<GameObject>();
		Units(snapshot, units);
		let size = scene.Environment.streamCellSize;
		let unitKeys = scope Dictionary<uint32, int64>();
		bool moved = false;
		for (let unit in units)
		{
			let position = unit.Transform.Position;
			let key = Key((int32)Math.Floor(position.x / size), (int32)Math.Floor(position.z / size));
			unitKeys[unit.Id] = key;
			moved |= key != sourceKey;
		}
		if (!moved)
		{
			parts[sourceKey] = new String(text);
			return true;
		}
		let children = new Dictionary<uint32, List<uint32>>();
		defer { DeleteDictionaryAndValues!(children); }
		for (let id in order)
		{
			let parent = parents[id];
			if (parent == 0 || !declared.Contains(parent)) continue;
			if (!children.TryGetValue(parent, var list)) children[parent] = list = new .();
			list.Add(id);
		}
		void AppendTree(uint32 id, String destination)
		{
			destination.Append(blocks[id]);
			if (children.TryGetValue(id, let list))
				for (let child in list) AppendTree(child, destination);
		}
		let assigned = scope HashSet<uint32>();
		for (let unit in units)
		{
			let key = unitKeys[unit.Id];
			if (!parts.TryGetValue(key, var destination))
			{
				parts[key] = destination = new String();
				if (major >= 1) destination.AppendF("format {} 0\n", major);
				destination.AppendF("cell {} {}\n", KeyX(key), KeyZ(key));
			}
			AppendTree(unit.Id, destination);
			assigned.Add(unit.Id);
		}
		// A root the projection did not reach (a cell holding objects that no longer
		// stream, for example) keeps the whole document in its saved cell.
		for (let id in order)
		{
			if (parents[id] != 0 && declared.Contains(parents[id])) continue;
			if (assigned.Contains(id)) continue;
			DeleteDictionaryAndValues!(parts);
			parts[sourceKey] = new String(text);
			return true;
		}
		return true;
	}

	// Both fragments have already passed format preflight. Keep opaque component
	// text intact while composing one version header (including legacy, schema 1
	// and owner-advertising schema 2). The merged cell keeps the newest revision.
	static bool AppendCellText(String destination, StringView addition)
	{
		if (!SceneFormat.Accept(destination, var destinationMajor)) return false;
		if (!SceneFormat.Accept(addition, var additionMajor)) return false;
		if (destination.IsEmpty) { destination.Set(addition); return true; }
		if (!destination.EndsWith('\n')) destination.Append('\n');
		for (let line in addition.Split('\n'))
		{
			var trimmed = line; trimmed.Trim();
			if (trimmed == "format 1 0" || trimmed == "format 2 0") continue;
			destination.Append(line); destination.Append('\n');
		}
		let revision = Math.Max(destinationMajor, additionMajor);
		// Legacy fragments may already carry an owner from before the gate.
		let contentRevision = SceneFormat.HasPhysicsOwner(destination) ? 2 : revision;
		if (destinationMajor == 0)
		{
			if (contentRevision >= 1) destination.Insert(0, contentRevision >= 2 ? "format 2 0\n" : "format 1 0\n");
		}
		else if (contentRevision >= 2 && destinationMajor < 2)
		{
			let body = scope String(destination.Substring("format 1 0\n".Length));
			destination.Set("format 2 0\n");
			destination.Append(body);
		}
		return true;
	}

	// Cell roots can keep parents in the always-loaded folder hierarchy. Project
	// only that hierarchy, with canonical root coordinates, before linking held
	// objects. No live component or unrelated mesh is needed for their world pose.
	void CopyStandInFolders(Scene scene, Scene snapshot)
	{
		void Walk(GameObject source, Transform parent)
		{
			if (!source.IsFolder || source.Transient || source.IsDestroyed) return;
			let copy = snapshot.CreateGameObjectWithId(source.Name, source.Id, parent);
			copy.IsFolder = true;
			copy.SetActive(source.ActiveSelf);
			copy.Transform.LocalPosition = source.Transform.LocalPosition + (parent == null ? Origin : Vector3.Zero);
			copy.Transform.LocalRotation = source.Transform.LocalRotation;
			copy.Transform.LocalScale = source.Transform.LocalScale;
			for (let child in source.Transform.Children) Walk(child.GameObject, copy.Transform);
		}
		for (let root in scene.Roots) Walk(root, null);
	}

	bool ProjectStandIn(Scene scene, StringView text, EditMesh edit)
	{
		// Isolated render-only projection: no live activation, scripts or physics.
		// Cell roots use canonical absolute coordinates, independent of Origin.
		let snapshot = scope Scene();
		CopyStandInFolders(scene, snapshot);
		if (!SceneSerializer.CanLoadCell(snapshot, text) || !SceneSerializer.LoadStandInObjects(snapshot, text)) return false;
		let roots = scope List<GameObject>();
		for (let root in snapshot.Roots) roots.Add(root);
		BuildStandIn(roots, .Zero, edit);
		return true;
	}

	bool WriteProjectedStandIn(Scene scene, StringView file, StringView text)
	{
		let edit = scope EditMesh();
		if (!ProjectStandIn(scene, text, edit)) return false;
		return WriteStandInMesh(file, edit);
	}

	/// Makes a cell's stand-in again after its file was changed outside the streamer. scene: its world's file, as text.
	public static bool RemakeStandIn(StringView scene, StringView cellFile, StringView cell)
	{
		let world = scope Scene();
		if (!SceneSerializer.LoadStandInObjects(world, scene))
			return false;
		let file = scope String(cellFile, 0, cellFile.Length - ".tcell".Length);
		file.Append(".standin.tmesh");
		return scope WorldStreamer().WriteProjectedStandIn(world, file, cell);
	}

	static bool DeleteDocument(StringView path)
	{
		if (!File.Exists(path) && !Directory.Exists(path)) return true;
		if (Directory.Exists(path) || File.Delete(path) case .Err)
		{
			Log.Error(scope $"Streamed world save failed: could not delete {path}.");
			return false;
		}
		Assets.Forget(Assets.MakeRelative(path, .. scope .()));
		return true;
	}

	/// A cell's stand-in: its Mesh Renderers merged (in their colours), cut down, and written as a .tmesh drawn in
	/// its place while it is not loaded.
	bool WriteStandIn(StringView file, List<GameObject> units, Vector3 origin)
	{
		let edit = scope EditMesh();
		BuildStandIn(units, origin, edit);
		return WriteStandInMesh(file, edit);
	}

	void BuildStandIn(List<GameObject> units, Vector3 origin, EditMesh edit)
	{
		void Add(MeshRenderer renderer)
		{
			if (!renderer.Enabled || renderer.shadowOnly)
				return;
			let world = renderer.Transform.LocalToWorld;
			let tint = renderer.color;
			void AddMesh(Mesh mesh, Color partColor)
			{
				if (mesh == null || mesh.IsDynamic)
					return;
				let first = (int32)edit.positions.Count;
				for (let vertex in mesh.Vertices)
					edit.positions.Add(world.TransformPoint(vertex.position) + origin);
				for (int i = 0; i + 2 < mesh.Indices.Count; i += 3)
				{
					let face = edit.AddFace();
					for (int k < 3)
					{
						let index = mesh.Indices[i + k];
						let abgr = mesh.Vertices[(int)index].color;
						let c = Color((abgr & 0xFF) / 255.0f, ((abgr >> 8) & 0xFF) / 255.0f, ((abgr >> 16) & 0xFF) / 255.0f, 1);
						face.Add(first + (int32)index, .Zero, .(c.r * tint.r * partColor.r, c.g * tint.g * partColor.g, c.b * tint.b * partColor.b, 1));
					}
				}
			}
			let parts = renderer.DrawnParts;
			if (parts != null)
			{
				for (let part in parts)
				{
					if (!part.hidden && !part.shadowOnly)
						AddMesh(part.mesh, part.material?.color ?? .White);
				}
			}
			else
				AddMesh(renderer.ActiveMesh, renderer.ActiveMaterial?.color ?? .White);
		}
		void Walk(GameObject gameObject)
		{
			if (!gameObject.ActiveSelf)
				return;
			if (gameObject.HasComponent<MeshRenderer>())
				Add(gameObject.GetComponent<MeshRenderer>());
			for (let child in gameObject.Transform.Children)
				Walk(child.GameObject);
		}
		for (let unit in units)
			if (unit.ActiveInHierarchy) Walk(unit);
		let triangles = MeshOps.TriangleCount(edit);
		if (triangles > StandInTriangles)
			MeshOps.Decimate(edit, (float)StandInTriangles / triangles);
	}

	bool WriteStandInMesh(StringView file, EditMesh edit)
	{
		if (edit.faces.IsEmpty) return DeleteDocument(file);
		let text = scope String();
		edit.Write(text);
		if (!SceneDocumentFile.Write(file, text)) return false;
		Assets.Forget(Assets.MakeRelative(file, .. scope .()));
		return true;
	}

	// ---- loading and taking out ----

	/// Adds a cell's objects now (its file, or the text held for it).
	public bool LoadNow(Scene scene, int64 key)
	{
		if (mLoaded.Contains(key)) return true;
		let text = scope String();
		if (mHeld.TryGetValue(key, let held))
			text.Set(held);
		else if (AssetPack.ReadAllText(CellFile(key, .. scope .()), text) case .Err)
			return false;
		// Keep held text and pending loads until the complete fragment is accepted.
		if (!Add(scene, key, text)) return false;
		if (mHeld.GetAndRemove(key) case .Ok(let retained)) delete retained.value;
		if (mLoading.GetAndRemove(key) case .Ok(let pending)) delete pending.value;
		return true;
	}

	bool Add(Scene scene, int64 key, StringView text)
	{
		// The objects keep their ids: references to them (and theirs to what is always loaded) still work.
		let created = scope List<GameObject>();
		if (!SceneSerializer.CanLoadCell(scene, text) || !SceneSerializer.LoadObjects(scene, text, created)) return false;
		// A world moved by the floating origin: the cell's objects come in where the world now is. Those in folders
		// already are, as the folders were moved with the rest.
		if (Origin != .Zero)
		{
			for (let object in created)
			{
				if (object.Transform.Parent == null)
					object.Transform.Position = object.Transform.Position - Origin;
			}
		}
		mLoaded.Add(key);
		CellsAdded++;
		Report(mCameIn, key);
		HideStandIn(scene, key);
		return true;
	}

	/// Takes a cell's objects out of the scene. In the editor (hold) they are kept as text for the next save.
	public void Unload(Scene scene, int64 key, bool hold)
	{
		let units = scope List<GameObject>();
		UnitsIn(scene, key, units);
		// A saved partial cell can still hold offline residents. Never replace that
		// fragment with just its live newcomers when the editor unloads it again.
		if (!units.IsEmpty && (hold || mHeld.ContainsKey(key)))
		{
			let liveText = scope String();
			liveText.AppendF("cell {} {}\n", KeyX(key), KeyZ(key));
			SceneSerializer.SaveObjects(units, liveText, Origin);
			let text = new String();
			if (mHeld.TryGetValue(key, let old)) text.Set(old);
			if (!AppendCellText(text, liveText)) { delete text; return; }
			if (mHeld.GetAndRemove(key) case .Ok(let previous)) delete previous.value;
			mHeld[key] = text;
			mCells.Add(key);
		}
		// A request may have captured the old offline fragment before this unload
		// merged live residents into mHeld. Never consume the new fragment after
		// activating that stale copy (or reactivate an explicitly evicted cell).
		if (mLoading.GetAndRemove(key) case .Ok(let pending)) delete pending.value;
		scene.DestroyImmediate(units);
		mLoaded.Remove(key);
		CellsRemoved++;
		Report(mWentOut, key);
	}

	/// Loads every cell within the Load Radius of a position at once (opening a scene in the editor, or the first
	/// frame of the game, so that nobody starts on missing ground).
	public void LoadAround(Scene scene, Vector3 position, float extra = 0)
	{
		for (let key in mCells)
		{
			if (!mLoaded.Contains(key) && Distance(scene, key, position) <= scene.Environment.streamLoadRadius + extra)
				LoadNow(scene, key);
		}
		for (let key in mHeld.Keys)
		{
			if (!mLoaded.Contains(key) && Distance(scene, key, position) <= scene.Environment.streamLoadRadius + extra)
				LoadNow(scene, key);
		}
	}

	/// Takes out every loaded cell beyond the Load Radius of all sources, keeping its text (the editor, before Play).
	public void UnloadFar(Scene scene)
	{
		let sources = scope List<(Vector3 position, float extra)>();
		Sources(scene, sources);
		// With no source yet the game would not stream at all.
		if (sources.IsEmpty)
			return;
		let far = scope List<int64>();
		for (let key in mLoaded)
		{
			bool near = false;
			for (let source in sources)
				near |= Distance(scene, key, source.position) <= scene.Environment.streamLoadRadius + source.extra;
			if (!near)
				far.Add(key);
		}
		for (let key in far)
			Unload(scene, key, true);
	}

	/// Where the world streams round: the Streaming Sources, else the scene's cameras.
	public void Sources(Scene scene, List<(Vector3 position, float extra)> sources)
	{
		for (let source in scene.Components<StreamingSource>(.. scope .()))
		{
			if (source.GameObject.ActiveInHierarchy)
				sources.Add((source.Transform.Position, source.extraRadius));
		}
		if (!sources.IsEmpty)
			return;
		for (let camera in scene.Cameras)
		{
			if (camera.IsActiveAndEnabled)
				sources.Add((camera.Transform.Position, 0));
		}
	}

	/// One frame of streaming while the game runs: cells come in round the sources (read in the background, one
	/// added a frame), far ones go, stand-ins show for the cells between, and the floating origin follows.
	public void Update(Scene scene)
	{
		defer UpdateEvents(scene);
		let env = scene.Environment;
		let sources = scope List<(Vector3 position, float extra)>();
		Sources(scene, sources);
		if (sources.IsEmpty)
		{
			for (let load in mLoading.Values) delete load;
			mLoading.Clear();
			return;
		}
		if (env.floatingOrigin > 0 && scene.Network == null)
		{
			let first = sources[0].position;
			if (Math.Sqrt(first.x * first.x + first.z * first.z) > env.floatingOrigin)
			{
				let size = env.streamCellSize;
				ShiftOrigin(scene, .(Math.Round(first.x / size) * size, 0, Math.Round(first.z / size) * size));
				sources.Clear();
				Sources(scene, sources);
			}
		}
		// Requests may outlive the source/radius that needed them. Cancel before
		// scheduling or completing any load, including ready held-text requests.
		// This also frees the read budget for cells now needed by another source.
		let withdrawn = scope List<int64>();
		for (let key in mLoading.Keys)
		{
			bool wanted = false;
			for (let source in sources)
				if (Distance(scene, key, source.position) <= env.streamLoadRadius + source.extra)
				{
					wanted = true;
					break;
				}
			if (!wanted) withdrawn.Add(key);
		}
		for (let key in withdrawn)
			if (mLoading.GetAndRemove(key) case .Ok(let pending)) delete pending.value;
		// The first frame: what is near the sources now, at once.
		if (!mPrimed)
		{
			mPrimed = true;
			for (let source in sources)
				LoadAround(scene, source.position, source.extra);
		}

		let unload = scope List<int64>();
		for (let key in mCells)
		{
			float nearest = float.MaxValue;
			float extra = 0;
			for (let source in sources)
			{
				let distance = Distance(scene, key, source.position) - source.extra;
				if (distance < nearest)
				{
					nearest = distance;
					extra = source.extra;
				}
			}
			let loaded = mLoaded.Contains(key);
			if (!loaded && nearest <= env.streamLoadRadius && !mLoading.ContainsKey(key) && mLoading.Count < MaxLoading)
			{
				let held = mHeld.GetValueOrDefault(key);
				mLoading[key] = new CellLoad(CellFile(key, .. scope .()), held);
			}
			else if (loaded && nearest > env.streamLoadRadius + env.streamCellSize * 0.5f)
				unload.Add(key);
			if (!loaded && nearest <= env.streamStandInRadius)
				ShowStandIn(scene, key);
			else if (loaded || nearest > env.streamStandInRadius + env.streamCellSize)
				HideStandIn(scene, key);
		}
		for (let key in unload)
			Unload(scene, key, false);
		// One cell added a frame, once its file and what it names are loaded, so that there is no hitch.
		int64 ready = 0;
		bool found = false;
		for (let (key, load) in mLoading)
		{
			if (load.Step())
			{
				ready = key;
				found = true;
				break;
			}
		}
		if (found && mLoading.GetAndRemove(ready) case .Ok(let pair))
		{
			let load = pair.value;
			// Consume held text only after successful activation, just as in LoadNow.
			if (!load.Failed && load.MatchesSource(mHeld.GetValueOrDefault(ready)) && Add(scene, ready, load.Text))
				if (mHeld.GetAndRemove(ready) case .Ok(let held)) delete held.value;
			delete load;
		}
	}

	/// Moves the whole scene back by shift (the floating origin): every top-level object, physics bodies, characters
	/// and static colliders. Origin keeps the sum.
	public void ShiftOrigin(Scene scene, Vector3 shift)
	{
		for (let root in scene.Roots)
			root.Transform.Position = root.Transform.Position - shift;
		Origin += shift;
		for (let body in scene.Components<Rigidbody>(.. scope .()))
		{
			if (body.HasBody)
			{
				var state = body.State;
				state.position -= shift;
				body.SetState(state);
			}
		}
		for (let character in scene.Components<CharacterController>(.. scope .()))
		{
			if (character.HasCharacter)
				character.Teleport(character.Transform.Position, character.Velocity);
		}
		for (let component in scene.Components)
		{
			if (let collider = component as Collider)
			{
				if (!collider.HasComponent<Rigidbody>())
					collider.Refresh();
			}
		}
	}

	/// An always-loaded folder moved: the cell each offline resident belongs to may have
	/// changed and stand-ins baked through its old pose are wrong. Drops the cached
	/// previews and rebuilds the visible ones now from current folder poses and
	/// authoritative held/disk text, without activating anything or writing a file.
	/// The next successful save reassigns the cells and regenerates the stand-in files.
	public void InvalidatePreviews(Scene scene)
	{
		let visible = scope List<int64>();
		for (let key in mStandIns.Keys) visible.Add(key);
		for (let key in mCells) mStalePreviews.Add(key);
		for (let key in mHeld.Keys) mStalePreviews.Add(key);
		for (let key in visible)
		{
			HideStandIn(scene, key);
			ShowStandIn(scene, key);
		}
	}

	void ShowStandIn(Scene scene, int64 key)
	{
		if (mStandIns.TryGetValue(key, let id) && scene.FindById(id) != null)
			return;
		let file = StandInFile(key, .. scope .());
		let offlineMesh = scope EditMesh();
		bool project = mStalePreviews.Contains(key);
		String text = null;
		if (mHeld.TryGetValue(key, let held))
		{
			let live = scope List<GameObject>(); UnitsIn(scene, key, live);
			// The saved mesh contains the whole cell; live newcomers already draw.
			// Use only offline geometry, owned by the normal transient ModelMesh.
			if (!live.IsEmpty) project = true;
			if (project) text = held;
		}
		if (project)
		{
			if (text == null)
			{
				let diskText = scope String();
				if (AssetPack.ReadAllText(CellFile(key, .. scope .()), diskText) case .Err) return;
				if (!ProjectStandIn(scene, diskText, offlineMesh)) return;
			}
			else if (!ProjectStandIn(scene, text, offlineMesh)) return;
			if (offlineMesh.faces.IsEmpty) return;
		}
		else if (!AssetPack.Exists(file)) return;
		let standIn = scene.CreateGameObject(scope $"Stand-in {KeyX(key)},{KeyZ(key)}");
		standIn.Transient = true;
		standIn.Transform.Position = -Origin;
		let renderer = standIn.AddComponent<MeshRenderer>();
		if (project) standIn.AddComponent<ModelMesh>().Set(offlineMesh);
		else renderer.mesh.Set(Assets.MakeRelative(file, .. scope .()));
		renderer.flatShading = false;
		renderer.castShadows = false;
		mStandIns[key] = standIn.Id;
	}

	void HideStandIn(Scene scene, int64 key)
	{
		if (mStandIns.GetAndRemove(key) case .Ok(let pair))
		{
			let standIn = scene.FindById(pair.value);
			if (standIn != null)
				scene.DestroyImmediate(standIn);
		}
	}

	/// Shows the stand-in of every cell that is not loaded (the editor's view of the whole world).
	public void ShowAllStandIns(Scene scene)
	{
		for (let key in mCells)
		{
			if (!mLoaded.Contains(key))
				ShowStandIn(scene, key);
		}
	}

	public bool HasStandIn(Scene scene, int64 key) => mStandIns.TryGetValue(key, let id) && scene.FindById(id) != null;

	// ---- play mode in the editor ----

	/// The state to go back to when play mode stops (the scene itself comes back from its snapshot).
	public class State
	{
		public HashSet<int64> loaded = new .() ~ delete _;
		public Dictionary<int64, String> held = new .() ~ DeleteDictionaryAndValues!(_);
		public Vector3 origin;
	}

	public State SaveState()
	{
		let state = new State();
		for (let key in mLoaded)
			state.loaded.Add(key);
		for (let (key, text) in mHeld)
			state.held[key] = new String(text);
		state.origin = Origin;
		return state;
	}

	public void RestoreState(State state)
	{
		mLoaded.Clear();
		for (let key in state.loaded)
			mLoaded.Add(key);
		for (let text in mHeld.Values)
			delete text;
		mHeld.Clear();
		for (let (key, text) in state.held)
			mHeld[key] = new String(text);
		for (let load in mLoading.Values)
			delete load;
		mLoading.Clear();
		mStandIns.Clear();
		mStalePreviews.Clear();
		Origin = state.origin;
		mPrimed = false;
		ForgetEvents();
	}
}

/// A cell being read in the background: its file, then the models and textures it names.
class CellLoad
{
	String mPath = new .() ~ delete _;
	String mText = new .() ~ delete _;
	List<(String path, AssetLoader.Kind kind)> mReferences = new .() ~ { for (let entry in _) delete entry.path; delete _; };
	AssetLoader.Batch mBatch ~ delete _;
	Thread mThread ~ delete _;
	volatile bool mRead, mFailed;
	bool mFromHeld;

	public StringView Text => mText;
	public bool Failed => mFailed;

	public this(StringView path, String held)
	{
		mPath.Set(path);
		if (held != null)
		{
			mFromHeld = true;
			mText.Set(held);
			SceneManager.References(mText, mReferences);
			mRead = true;
			return;
		}
#if BF_PLATFORM_WASM
		Read();
#else
		mThread = new .(new => Read);
		mThread.SetName("Cell loading");
		mThread.Start(false);
#endif
	}

	public ~this()
	{
		mThread?.Join();
	}

	void Read()
	{
		if (AssetPack.ReadAllText(mPath, mText) case .Err)
			mFailed = true;
		else
			SceneManager.References(mText, mReferences);
		mRead = true;
	}

	/// Check the authoritative document after dependency waits and before creating
	/// any entities. A changed/deleted source needs a fresh request and asset scan.
	/// Compare bytes, not timestamps or sizes: editor replacements may retain both.
	public bool MatchesSource(String held)
	{
		bool matches;
		if (mFromHeld)
			matches = held != null && held == mText;
		else
		{
			let current = scope String();
			matches = held == null && AssetPack.ReadAllText(mPath, current) case .Ok && current == mText;
		}
		if (!matches)
			Log.Warning(scope $"Streamed cell source changed or became unreadable before activation: {mPath}. Discarding stale request; current data retained for retry.");
		return matches;
	}

	/// True once it is ready to add (or failed).
	public bool Step()
	{
		if (!mRead)
			return false;
		if (mFailed)
			return true;
		if (mBatch == null)
		{
			mBatch = new .();
			for (let entry in mReferences)
				AssetLoader.Add(mBatch, entry.path, entry.kind);
		}
		return mBatch.IsDone;
	}
}
