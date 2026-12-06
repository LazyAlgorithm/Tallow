using System.Threading;

namespace Stampede2D.Globals;

// Process-wide monotonic nonzero uint32 source for body/joint/collider tokens.
// Shared by every world, so a token from another world never matches here.
// shortcut: wraps after 4 billion tokens, widen to uint64 if that can happen.
public static class TokenSource
{
	private static int32 counter;

	// Last token handed out.
	public static uint32 Last => (uint32)Interlocked.Load(ref counter);

	// Never rewinds: loading a state from another process must not let its tokens be handed out again.
	public static void AdvanceTo(uint32 last)
	{
		int32 current = Interlocked.Load(ref counter);
		while ((uint32)current < last)
		{
			int32 seen = Interlocked.CompareExchange(ref counter, current, (int32)last);
			if (seen == current)
				break;
			current = seen;
		}
	}

	public static uint32 Next()
	{
		uint32 token = (uint32)Interlocked.Increment(ref counter);
		return token != 0 ? token : (uint32)Interlocked.Increment(ref counter);
	}

	// Reserve a whole topology edit without wrapping or consuming a partial range.
	public static bool TryReserve(uint32 count, out uint32 previous)
	{
		previous = 0;
		int32 current = Interlocked.Load(ref counter);
		while (count <= uint32.MaxValue - (uint32)current)
		{
			int32 seen = Interlocked.CompareExchange(ref counter, current, (int32)((uint32)current + count));
			if (seen == current)
			{
				previous = (uint32)current;
				return true;
			}
			current = seen;
		}
		return false;
	}
}
