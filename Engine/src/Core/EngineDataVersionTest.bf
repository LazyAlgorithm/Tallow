using System;

namespace Tallow;

static class EngineDataVersionTest
{
	public static int Run()
	{
		int failed = 0;
		let error = scope String();
		for (let text in StringView[]("name = Legacy\n", "minimumEngineDataVersion = 0", "minimumEngineDataVersion = 1",
			"minimumEngineDataVersion = 2",
			"\xEF\xBB\xBFminimumEngineDataVersion\t=\t0001\r\n", "# minimumEngineDataVersion = 3\nname = IgnoreComment"))
		{
			if (!EngineDataVersion.Accept(text, var minimum, error)) failed++;
		}
		for (let value in StringView[]("", "-1", "+1", "1.0", "1e0", "\"1\"", "1 extra", "1 # comment", "4294967296", "1\0"))
		{
			if (EngineDataVersion.Accept(scope $"minimumEngineDataVersion = {value}", var minimum, error)) failed++;
		}
		for (let text in StringView[]("minimumEngineDataVersion", "minimumEngineDataVersion 2", "minimumEngineDataVersion = 1\nminimumEngineDataVersion = 0",
			"minimumEngineDataVersion = 3", "\xEF\xBB\xBFminimumEngineDataVersion = 4294967295", "name = Late\nminimumEngineDataVersion = 3"))
		{
			if (EngineDataVersion.Accept(text, var minimum, error)) failed++;
		}
		if (!EngineDataVersion.Read("minimumEngineDataVersion = 4294967295", var maximum, error) || maximum != uint32.MaxValue) failed++;
		if (!EngineDataVersion.Accept("minimumEngineDataVersionNote = 2", var ignored, error) || ignored != 0) failed++;
		Console.WriteLine(scope $"D3b minimum-engine RESULT {(failed == 0 ? "PASS" : "FAIL")}");
		return failed == 0 ? 0 : 1;
	}
}
