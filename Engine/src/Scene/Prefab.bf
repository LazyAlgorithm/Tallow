using System;
using System.Collections;
using System.IO;

namespace Tallow;

/// What an object placed from a linked prefab keeps of it (GameObject.PrefabLink).
class PrefabLinkInfo
{
	/// The prefab file, on the object placed from it; empty on the objects in it.
	public String path = new .() ~ delete _;
	/// Which object of the prefab file this is.
	public uint32 id;
	/// The "prefabkeep" line: what was changed on it, which changes to the prefab leave alone.
	public String keep = new .() ~ delete _;
}

/// Prefabs are saved object trees (.tprefab files) that can be stamped into any scene.
static class Prefab
{
	/// Whether loaded objects know the prefab they were placed from: only the editor needs it.
	public static bool KeepLinks;
	static Dictionary<String, String> sCache = new .() ~ DeleteDictionaryAndKeysAndValues!(_);

	/// Writes an object and its children to a prefab file.
	public static bool Save(GameObject root, StringView path)
	{
		if (!SceneFormat.CanOverwrite(path)) return false;
		let text = scope String();
		// The file itself is not placed from a prefab, whatever the object was.
		let link = root.PrefabLink;
		root.PrefabLink = null;
		SceneSerializer.SaveObjectTree(root, text);
		root.PrefabLink = link;
		let activationError = scope String();
		uint32 previous = 0;
		if (!ProjectMetadata.Activate(SceneFormat.DataRevision(text), out previous, activationError))
		{
			Log.Error(activationError);
			return false;
		}
		if (!SceneDocumentFile.Write(path, text))
		{
			let rollbackError = scope String();
			if (!ProjectMetadata.Restore(previous, rollbackError)) Log.Error(rollbackError);
			return false;
		}
		ClearCache();
		return true;
	}

	/// Creates a copy of a prefab. The path is relative to the project folder (or absolute).
	///
	/// In multiplayer a prefab whose root has a Network Identity is a shared object: created on the server it appears
	/// on every machine, and on a client this returns null because the server's copy is the one that will arrive.
	public static GameObject Instantiate(Scene scene, StringView path) => Share(scene, Create(scene, path), path);

	static GameObject Share(Scene scene, GameObject root, StringView path)
	{
		let network = scene.Network;
		if (root == null || network == null || network.Mode == .Offline || !root.GetComponent<NetworkIdentity>().IsValid)
			return root;
		if (network.IsServer)
		{
			network.Adopt(root, path);
			return root;
		}
		scene.DestroyImmediate(root);
		return null;
	}

	/// Creates a copy on this machine only, whatever the prefab contains.
	public static GameObject Create(Scene scene, StringView path)
	{
		String text;
		if (!sCache.TryGetValueAlt(path, out text))
		{
			text = new String();
			let full = scope String();
			Assets.ResolvePath(path, full);
			if (AssetPack.ReadAllText(full, text) case .Err)
			{
				Log.Error(scope $"Prefab not found: {path}");
				delete text;
				return null;
			}
			sCache[new String(path)] = text;
		}
		let root = SceneSerializer.Instantiate(scene, text);
		// A prefab is saved wherever its source object stood; callers position the copy.
		if (root != null && root.Transform.Parent != null)
			root.Transform.SetParent(null, false);
		if (root != null)
			String.NewOrSet!(root.SpawnedFrom, path);
		return root;
	}

	public static GameObject Instantiate(Scene scene, StringView path, Vector3 position, Quaternion rotation)
	{
		let root = Create(scene, path);
		if (root != null)
			root.Transform.SetPositionAndRotation(position, rotation);
		return Share(scene, root, path);
	}

	/// Forget cached prefab text (the editor calls this when files change).
	public static void ClearCache()
	{
		for (let entry in sCache)
		{
			delete entry.key;
			delete entry.value;
		}
		sCache.Clear();
	}
}
