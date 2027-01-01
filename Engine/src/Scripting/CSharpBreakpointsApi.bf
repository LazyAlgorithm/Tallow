using System;

namespace Tallow;

/// Breakpoints in C# (Managed/Tallow.API/Breakpoint.cs). The editor sets these; in a game nothing ever stops.
[CSharpExpose]
static class CSharpBreakpoints
{
	public static function bool(StringView file, StringView key) sWanted;
	public static function void(StringView file, StringView key, int32 line, StringView values) sStop;

	[CSharpExpose]
	public static bool Wanted(StringView file, StringView key) => sWanted != null && sWanted(file, key);

	/// Returns when the editor continues.
	[CSharpExpose]
	public static void Stop(StringView file, StringView key, int32 line, StringView values)
	{
		if (sStop != null)
			sStop(file, key, line, values);
	}
}
