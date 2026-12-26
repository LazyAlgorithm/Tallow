// Jolt's thread pool, used like small physics steps: none may hang because one worker is slow to wake.
// D=build/native/_deps/joltphysics-src; g++ -O2 -std=c++17 -I$D tests/physics-threads/jolt.cpp \
//   $D/Jolt/Core/{JobSystemThreadPool,JobSystemWithBarrier,Semaphore,Memory,Color,IssueReporting}.cpp -pthread -o /tmp/pool && /tmp/pool
#include <Jolt/Jolt.h>
#include <Jolt/Core/JobSystemThreadPool.h>
#include <atomic>
#include <chrono>
#include <cstdio>

using namespace JPH;
using Clock = std::chrono::steady_clock;

int main()
{
	RegisterDefaultAllocator();
	bool ok = true;
	for (int workers : { 1, 2, 3, 7 })
	{
		JobSystemThreadPool pool(2048, 8, workers);
		std::atomic<int> ran { 0 };
		int made = 0;
		double worst = 0;
		// Long enough for the queue to come round dozens of times; the hang showed up in every run of this length.
		for (auto end = Clock::now() + std::chrono::seconds(10); Clock::now() < end; std::this_thread::sleep_for(std::chrono::microseconds(1800)))
		{
			auto start = Clock::now();
			JobSystem::Barrier *barrier = pool.CreateBarrier();
			JobHandle next;
			for (int i = 11; i >= 0; --i, ++made)
			{
				next = pool.CreateJob("step", Color::sRed, [next, &ran] { ran++; if (next.IsValid()) next.RemoveDependency(); }, i == 0 ? 0 : 1);
				barrier->AddJob(next);
			}
			pool.WaitForJobs(barrier);
			pool.DestroyBarrier(barrier);
			double ms = std::chrono::duration<double, std::milli>(Clock::now() - start).count();
			if (ms > worst) worst = ms;
		}
		bool good = worst < 20 && ran == made;
		ok &= good;
		printf("%s: %d workers, slowest step %.1f ms, %d of %d jobs ran\n", good ? "ok" : "FAIL", workers, worst, ran.load(), made);
	}
	return ok ? 0 : 1;
}
