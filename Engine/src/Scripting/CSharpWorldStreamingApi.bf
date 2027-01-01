using System;

namespace Tallow;

/// A streamed world's events for C# (Managed/Tallow.API/WorldStreaming.cs), for the scene the game is playing.
[CSharpExpose]
static class CSharpWorldStreaming
{
	static WorldStreamer Active() => CSharpRuntime.PhysicsScene(CSharpRuntime.Session)?.Streamer;

	/// Whether the game listens: the events are only kept while it does.
	[CSharpExpose]
	public static void Listen(bool on) => WorldStreamer.RecordEvents = on;

	[CSharpExpose]
	public static float CellSize() => CSharpRuntime.PhysicsScene(CSharpRuntime.Session)?.Environment.streamCellSize ?? 0;

	/// The next cell that came in (kind 0), went out (1) or changed relevance (2): x in the high 32 bits, z in the low
	/// ones; the lowest number of all when there is none.
	[CSharpExpose]
	public static int64 Take(int32 kind)
	{
		let streamer = Active();
		if (streamer != null && streamer.TakeEvent(kind, let key))
			return key;
		return int64.MinValue;
	}

	/// The client the next relevance change is for, doubled, plus 1 when the cell is now relevant; -1 when there is none.
	[CSharpExpose]
	public static int32 NextRelevance()
	{
		let streamer = Active();
		if (streamer != null && streamer.NextRelevance(let client, let relevant))
			return client * 2 + (relevant ? 1 : 0);
		return -1;
	}
}
