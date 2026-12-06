using System;
using System.Collections;
using Stampede2D.Bodies;

namespace Stampede2D;

// The last `capacity` states, for rollback. Only the newest is held in full; each
// older one keeps just the blocks that differ from the next newer one, so bodies,
// shapes and joints that did not change (sleeping islands, static geometry) cost
// no memory.
// shortcut: Save still serializes and compares the whole world (O(world) time);
// track dirty slots if save time, not memory, becomes the budget problem.
public class SnapshotRing
{
	private const int BlockSize = 64;

	private class Entry
	{
		public uint64 tick;
		public int length;
		public List<int32> blocks = new .() ~ delete _;
		public List<uint8> bytes = new .() ~ delete _;
	}

	private Entry[] entries ~ DeleteContainerAndItems!(_);
	private List<uint8> newest = new .() ~ delete _;
	private int head;
	private int count;

	public this(int capacity)
	{
		entries = new Entry[Math.Max(capacity, 1)];
		for (int i < entries.Count)
			entries[i] = new Entry();
	}

	public int Capacity => entries.Count;
	public int Count => count;
	public uint64 NewestTick => count > 0 ? entries[head].tick : 0;
	public uint64 OldestTick => count > 0 ? entries[Index(count - 1)].tick : 0;

	// Payload bytes held now: one full state plus the older deltas.
	public int StoredBytes
	{
		get
		{
			if (count == 0)
				return 0;
			int total = newest.Count;
			for (int age = 1; age < count; age++)
			{
				Entry entry = entries[Index(age)];
				total += entry.bytes.Count + entry.blocks.Count * sizeof(int32);
			}
			return total;
		}
	}

	// Call once per tick, between steps. Saving a tick that is already held (or
	// older) replaces it and everything newer.
	public void Save(PhysicsWorld world)
	{
		using (world.[Friend]syncMonitor.Enter())
		{
			world.[Friend]BuildState();
			List<uint8> state = world.[Friend]stateBuffer;
			uint64 tick = world.[Friend]tickCount;

			while (count > 0 && entries[head].tick >= tick)
				DropNewest();
			if (count > 0)
				MakeDelta(entries[head], newest, state);

			head = (head + 1) % entries.Count;
			count = Math.Min(count + 1, entries.Count);
			Entry entry = entries[head];
			entry.tick = tick;
			entry.blocks.Clear();
			entry.bytes.Clear();
			newest.Clear();
			newest.AddRange(state);
		}
	}

	// Rewinds the world to `tick` and forgets newer entries. False (nothing
	// changed) if the tick is not held. Pending commands are left alone: follow
	// with CommandLog.Replay.
	public bool Restore(PhysicsWorld world, uint64 tick)
	{
		using (world.[Friend]syncMonitor.Enter())
		{
			int age = Find(tick);
			if (age < 0)
				return false;
			for (int i < age)
				DropNewest();
			return world.[Friend]RestoreBody(newest);
		}
	}

	// The full state held for `tick`: what SaveState wrote then, without its header.
	public bool CopyState(uint64 tick, List<uint8> output)
	{
		int age = Find(tick);
		if (age < 0)
			return false;
		output.Clear();
		output.AddRange(newest);
		for (int i = 1; i <= age; i++)
			Apply(entries[Index(i)], output);
		return true;
	}

	private int Index(int age) => (head - age + entries.Count) % entries.Count;

	private int Find(uint64 tick)
	{
		for (int age < count)
			if (entries[Index(age)].tick == tick)
				return age;
		return -1;
	}

	private void DropNewest()
	{
		head = Index(1);
		count--;
		if (count > 0)
			Apply(entries[head], newest);
	}

	private static void MakeDelta(Entry entry, List<uint8> older, List<uint8> newer)
	{
		entry.length = older.Count;
		entry.blocks.Clear();
		entry.bytes.Clear();
		for (int start = 0; start < older.Count; start += BlockSize)
		{
			int size = Math.Min(BlockSize, older.Count - start);
			if (start + size <= newer.Count && Internal.MemCmp(older.Ptr + start, newer.Ptr + start, size) == 0)
				continue;
			entry.blocks.Add((int32)(start / BlockSize));
			entry.bytes.AddRange(Span<uint8>(older.Ptr + start, size));
		}
	}

	private static void Apply(Entry entry, List<uint8> state)
	{
		state.Resize(entry.length);
		int read = 0;
		for (int32 block in entry.blocks)
		{
			int start = (int)block * BlockSize;
			int size = Math.Min(BlockSize, entry.length - start);
			Internal.MemCpy(state.Ptr + start, entry.bytes.Ptr + read, size);
			read += size;
		}
	}
}

// Records host commands so a rollback can apply them again. Only commands are
// recorded: bodies and shapes added or removed directly are the host's to redo.
public class CommandLog
{
	private List<PhysicsCommand> commands = new .() ~ delete _;

	public int Count => commands.Count;

	// QueueCommand, remembering the command with the tick it will really run on.
	public void Queue(PhysicsWorld world, PhysicsCommand command)
	{
		var recorded = command;
		recorded.targetTick = Math.Max(command.targetTick, world.TickCount);
		commands.Add(recorded);
		world.QueueCommand(recorded);
	}

	// Replaces the world's pending host commands with every recorded command due
	// at `fromTick` or later, in the order recorded.
	public void Replay(PhysicsWorld world, uint64 fromTick)
	{
		using (world.[Friend]syncMonitor.Enter())
		{
			world.[Friend]commands.RemoveHostCommands();
			for (let command in commands)
				if (command.targetTick >= fromTick)
					world.QueueCommand(command);
		}
	}

	// Forgets commands no rollback can reach any more (pass the ring's OldestTick).
	public void DiscardBefore(uint64 tick)
	{
		int write = 0;
		for (let command in commands)
			if (command.targetTick >= tick)
				commands[write++] = command;
		commands.Resize(write);
	}
}
