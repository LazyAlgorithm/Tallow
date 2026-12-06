using System;
using System.Collections;
using System.Diagnostics;
using System.Threading;

namespace Stampede2D.Threading;

// Body for one element of a dispatched range. A function pointer (not a
// delegate) keeps dispatch allocation-free: the caller passes whatever state it
// needs through `context` and no closure is ever created.
public typealias RangeBodyFunc = function void(void* context, int32 index);

// A host-owned scheduler that replaces the built-in pool (SetJobExecutor).
// DispatchRange must run body(context, i) exactly once for every i in
// [start, start + count), in any order and on any threads, and return only after
// all of them finished, with their writes visible to the caller. It must not
// allocate if Step() is to stay allocation free.
public interface IJobExecutor
{
	// Threads that may run range elements, including the caller. Read once, when
	// the executor is installed; it only affects how work is sliced.
	int32 ThreadCount { get; }

	void DispatchRange(int32 start, int32 count, RangeBodyFunc body, void* context);
}

// Persistent zero-allocation worker pool used to fan independent simulation
// stages across cores.
//
// Everything that allocates happens once in the constructor: the worker
// Threads, one WaitEvent per worker for wake-ups and one completion WaitEvent.
// Every DispatchRange afterwards only touches plain fields, two Interlocked
// counters, the wake events and the completion event, so a dispatch never
// creates objects, closures, boxes or strings.
//
// The calling thread is a first-class worker: it claims chunks from the same
// atomic cursor and only blocks on the completion event after the range is
// exhausted. With `workerCount == 0` the pool spawns nothing and executes every
// range inline on the calling thread, which is the single-thread parity mode.
//
// DispatchRange may be called from any single thread: the caller becomes the
// dispatcher for that call and executes range elements itself. Calls must not
// overlap (the dispatch slot is shared), which callers such as PhysicsWorld
// guarantee by serializing Step() behind one lock. Stop() likewise must not race
// an in-flight dispatch.
//
// Building with the STAMPEDE_NO_THREADS macro (BeefBuild -define=...) removes all
// thread creation: every pool then has zero workers and runs inline.
public class JobSystem
{
	// Safety cap for automatic pools so an implausible CPU count reported by the
	// platform cannot spawn an unbounded number of threads.
	public const int32 MaxWorkers = 256;

	// Indices are claimed in small chunks to keep Interlocked traffic low while
	// still guaranteeing that every index of the range runs exactly once.
	private const int32 RangeClaimSize = 16;

#if !STAMPEDE_NO_THREADS
	private List<Thread> workers = new .() ~ delete _;
	private List<WaitEvent> wakeEvents = new .() ~ delete _;
	private WaitEvent completionEvent;
#endif

	private IJobExecutor external; // host-owned, never deleted here

	private int32 workerCount;
	private bool started;

	// Dispatch state, only valid while a DispatchRange call is in flight.
	private int32 rangeStart;
	private int32 rangeCount;
	private RangeBodyFunc rangeBody;
	private void* rangeContext;

	// Next unclaimed index (in [0, rangeCount)) and the number of workers that
	// have not finished the current dispatch. Both are only touched atomically.
	private int32 nextIndex;
#if !STAMPEDE_NO_THREADS
	private int32 remainingWorkers;

	private volatile bool stopRequested;
#endif

	// Workers owned by the pool, excluding the calling thread.
	public int32 WorkerCount => workerCount;

	// Workers plus the calling thread, i.e. the maximum number of range elements
	// that can run concurrently.
	public int32 TotalThreadCount => workerCount + 1;

	public bool IsRunning => started;

	public bool IsExternal => external != null;

	public this()
	{
		Init(ComputeAutomaticWorkerCount());
	}

	public this(int32 workerCount)
	{
		Init(workerCount);
	}

	// Forwards every dispatch to the host's executor; spawns nothing.
	public this(IJobExecutor executor)
	{
		external = executor;
		workerCount = Math.Clamp(executor.ThreadCount - 1, 0, MaxWorkers);
		started = true;
	}

	public ~this()
	{
		Stop();
	}

	// One worker per logical CPU minus the calling thread, as the physics
	// pipeline plans specify. Machines with a single usable CPU fall back to the
	// inline single-thread mode.
	public static int32 ComputeAutomaticWorkerCount()
	{
#if STAMPEDE_NO_THREADS
		return 0;
#else
		int32 cpus = Platform.BfpSystem_GetNumLogicalCPUs(null);
		if (cpus <= 1)
			return 0;
		return Math.Clamp(cpus - 1, 0, MaxWorkers);
#endif
	}

	// Runs `body(context, start + i)` for every i in [0, count). Blocks until all
	// indices have completed. Callback execution order is intentionally
	// unspecified; every index runs exactly once on exactly one thread. The
	// calling thread participates as the dispatcher and may be any thread; only
	// one dispatch may be in flight at a time.
	public void DispatchRange(int32 start, int32 count, RangeBodyFunc body, void* context)
	{
		Debug.Assert(started);
		Debug.Assert(body != null);

		if (count <= 0)
			return;

		if (external != null)
		{
			external.DispatchRange(start, count, body, context);
			return;
		}

		// A range of one chunk has nothing to share, so waking workers only adds latency.
		if (workerCount == 0 || count <= RangeClaimSize)
		{
			for (int32 i = 0; i < count; i++)
				body(context, start + i);
			return;
		}

#if !STAMPEDE_NO_THREADS
		// Publish the dispatch, then the SeqCst exchanges reset the atomic
		// counters and hand the release edge to every thread that claims work.
		rangeStart = start;
		rangeCount = count;
		rangeBody = body;
		rangeContext = context;
		Interlocked.Exchange(ref nextIndex, 0);
		// The caller takes one chunk; wake no more workers than the rest can use.
		int32 helpers = Math.Min(workerCount, (count - 1) / RangeClaimSize);
		Interlocked.Exchange(ref remainingWorkers, helpers);

		for (int32 i = 0; i < helpers; i++)
			wakeEvents[i].Set();

		// The calling thread participates instead of idling while the workers run.
		ExecuteRange();

		completionEvent.WaitFor();
#endif
	}

	public void DispatchRange(int32 start, int32 count, RangeBodyFunc body)
	{
		DispatchRange(start, count, body, null);
	}

	// Joins and deletes every worker. Safe to call more than once, but it must not
	// race a DispatchRange call.
	public void Stop()
	{
		if (!started)
			return;
		started = false;

#if !STAMPEDE_NO_THREADS
		if (workerCount == 0 || external != null)
			return;

		stopRequested = true;
		Interlocked.Fence();

		for (int32 i = 0; i < workerCount; i++)
			wakeEvents[i].Set();

		for (int32 i = 0; i < workers.Count; i++)
		{
			Thread thread = workers[i];
			thread.Join();
			delete thread;
		}
		workers.Clear();

		for (int32 i = 0; i < wakeEvents.Count; i++)
			delete wakeEvents[i];
		wakeEvents.Clear();

		DeleteAndNullify!(completionEvent);
#endif
	}

	private void Init(int32 requestedWorkerCount)
	{
		Debug.Assert(requestedWorkerCount >= 0);
		started = true;

#if STAMPEDE_NO_THREADS
		workerCount = 0;
#else
		workerCount = Math.Clamp(requestedWorkerCount, 0, MaxWorkers);

		if (workerCount == 0)
			return;

		completionEvent = new .();
		wakeEvents.Reserve(workerCount);
		workers.Reserve(workerCount);

		for (int32 i = 0; i < workerCount; i++)
		{
			wakeEvents.Add(new .());

			// Each thread owns one captured index for its whole life; this is the
			// only closure the pool ever creates.
			int32 workerIndex = i;
			Thread thread = new Thread(new () => WorkerProc(workerIndex));
			workers.Add(thread);
			thread.Start(false);
		}
#endif
	}

#if !STAMPEDE_NO_THREADS

	// Worker loop: sleep until a dispatch or shutdown wake-up arrives, drain the
	// range, then publish completion. The wake event is auto-reset, so exactly
	// one signal is consumed per dispatch and no wake-up is ever lost.
	private void WorkerProc(int32 index)
	{
		WaitEvent wakeEvent = wakeEvents[index];
		while (true)
		{
			wakeEvent.WaitFor();
			if (stopRequested)
				return;

			ExecuteRange();

			if (Interlocked.Decrement(ref remainingWorkers) == 0)
				completionEvent.Set();
		}
	}

	// Claims chunks from the shared atomic cursor until the range is exhausted.
	// Reads of the dispatch fields happen after an Interlocked operation, so they
	// observe everything the dispatcher published before resetting the counters.
	private void ExecuteRange()
	{
		while (true)
		{
			int32 chunkStart = Interlocked.Add(ref nextIndex, RangeClaimSize) - RangeClaimSize;
			if (chunkStart >= rangeCount)
				return;

			int32 chunkEnd = Math.Min(chunkStart + RangeClaimSize, rangeCount);
			int32 start = rangeStart;
			RangeBodyFunc body = rangeBody;
			void* context = rangeContext;
			for (int32 i = chunkStart; i < chunkEnd; i++)
				body(context, start + i);
		}
	}
#endif
}
