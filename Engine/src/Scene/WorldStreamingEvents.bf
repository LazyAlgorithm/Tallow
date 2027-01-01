using System;
using System.Collections;

namespace Tallow;

/// What C# hears about a streamed world (WorldStreaming in Managed/Tallow.API/WorldStreaming.cs): cells that came into
/// the scene here and went out of it, and on a server the cells that came within reach of a client and left it.
extension WorldStreamer
{
	/// Whether a game listens. Nothing is kept otherwise.
	public static bool RecordEvents;

	List<int64> mCameIn = new .() ~ delete _;
	List<int64> mWentOut = new .() ~ delete _;
	List<(int32 client, bool relevant, int64 key)> mRelevance = new .() ~ delete _;
	/// Cells with nothing in them that are in reach (SceneEnvironment.streamEmptyCells).
	HashSet<int64> mEmpty = new .() ~ delete _;
	/// The cells in reach of each client.
	Dictionary<int32, HashSet<int64>> mClientCells = new .() ~ DeleteDictionaryAndValues!(_);
	bool mListening;

	void Report(List<int64> list, int64 key)
	{
		if (mListening)
			list.Add(key);
	}

	void ForgetEvents()
	{
		mListening = false;
		mCameIn.Clear();
		mWentOut.Clear();
		mRelevance.Clear();
		mEmpty.Clear();
		for (let cells in mClientCells.Values)
			delete cells;
		mClientCells.Clear();
	}

	/// The next cell that came in (kind 0), went out (1) or is in the relevance group (2); false when there is none.
	public bool TakeEvent(int32 kind, out int64 key)
	{
		key = 0;
		if (kind == 2)
		{
			if (mRelevance.IsEmpty)
				return false;
			key = mRelevance.PopFront().key;
			return true;
		}
		let list = kind == 0 ? mCameIn : mWentOut;
		if (list.IsEmpty)
			return false;
		key = list.PopFront();
		return true;
	}

	/// The client the next relevance change is for, and whether it is now relevant; false when there is none.
	public bool NextRelevance(out int32 client, out bool relevant)
	{
		client = 0;
		relevant = false;
		if (mRelevance.IsEmpty)
			return false;
		client = mRelevance[0].client;
		relevant = mRelevance[0].relevant;
		return true;
	}

	/// Adds the cells within reach of the sources, and takes out those a further half cell away (as loaded cells go).
	void Reach(Scene scene, List<(Vector3 position, float extra)> sources, HashSet<int64> cells, bool withContent, bool empty, delegate void(int64 key, bool near) changed)
	{
		let env = scene.Environment;
		let gone = scope List<int64>();
		for (let key in cells)
		{
			bool near = false;
			for (let source in sources)
				near |= Distance(scene, key, source.position) - source.extra <= env.streamLoadRadius + env.streamCellSize * 0.5f;
			if (!near || (!empty && !mCells.Contains(key)))
				gone.Add(key);
		}
		for (let key in gone)
		{
			cells.Remove(key);
			changed(key, false);
		}
		void Try(int64 key, (Vector3 position, float extra) source)
		{
			if (Distance(scene, key, source.position) - source.extra <= env.streamLoadRadius && cells.Add(key))
				changed(key, true);
		}
		for (let source in sources)
		{
			if (withContent)
			{
				for (let key in mCells)
					Try(key, source);
			}
			if (empty)
			{
				let reach = (int32)Math.Ceiling(Math.Max(env.streamLoadRadius + source.extra, 0) / env.streamCellSize);
				let middle = CellOf(scene, source.position);
				for (int32 x = -reach; x <= reach; x++)
				{
					for (int32 z = -reach; z <= reach; z++)
					{
						let key = Key(KeyX(middle) + x, KeyZ(middle) + z);
						if (!mCells.Contains(key) && !mLoaded.Contains(key))
							Try(key, source);
					}
				}
			}
		}
	}

	/// After a frame of streaming: empty cells, and what each client reaches.
	void UpdateEvents(Scene scene)
	{
		if (!RecordEvents)
		{
			if (mListening)
				ForgetEvents();
			return;
		}
		if (!mListening)
		{
			// Somebody has just begun to listen: the cells already here come first.
			mListening = true;
			mCameIn.Clear();
			for (let key in mLoaded)
				mCameIn.Add(key);
		}
		let empty = scene.Environment.streamEmptyCells;
		if (empty)
		{
			let sources = scope List<(Vector3 position, float extra)>();
			Sources(scene, sources);
			Reach(scene, sources, mEmpty, false, true, scope (key, near) => (near ? mCameIn : mWentOut).Add(key));
		}
		let network = scene.Network;
		if (network == null || !network.IsServer)
			return;
		let clients = scope List<int32>();
		network.GetClientIds(clients);
		for (let client in mClientCells.Keys)
		{
			if (!clients.Contains(client))
				clients.Add(client);
		}
		for (let client in clients)
		{
			if (!mClientCells.TryGetValue(client, var cells))
				mClientCells[client] = cells = new .();
			let sources = scope List<(Vector3 position, float extra)>();
			ClientSources(scene, network, client, sources);
			Reach(scene, sources, cells, true, empty, scope (key, near) => mRelevance.Add((client, near, key)));
			if (cells.IsEmpty && sources.IsEmpty)
			{
				mClientCells.Remove(client);
				delete cells;
			}
		}
	}

	/// Where the world streams round for a client: its own Streaming Sources, else its character.
	static void ClientSources(Scene scene, NetworkManager network, int32 client, List<(Vector3 position, float extra)> sources)
	{
		for (let source in scene.Components<StreamingSource>(.. scope .()))
		{
			if (!source.GameObject.ActiveInHierarchy)
				continue;
			for (var transform = source.Transform; transform != null; transform = transform.Parent)
			{
				let identity = transform.GameObject.GetComponent<NetworkIdentity>();
				if (identity == null)
					continue;
				if (identity.ownerId == client)
					sources.Add((source.Transform.Position, source.extraRadius));
				break;
			}
		}
		if (sources.IsEmpty)
		{
			let player = network.PlayerObject(client);
			if (player != null && !player.IsDestroyed)
				sources.Add((player.Transform.Position, 0));
		}
	}
}
