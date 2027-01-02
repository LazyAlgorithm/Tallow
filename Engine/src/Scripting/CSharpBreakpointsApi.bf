using System;

namespace Tallow;

/// Breakpoints in C# (Managed/Tallow.API/Breakpoint.cs). The editor sets these; in a game nothing ever stops.
[CSharpExpose]
static class CSharpBreakpoints
{
	public static function bool(StringView file, StringView key) sWanted;
	public static function int32(StringView file, int32 line, StringView values) sStop;

	[CSharpExpose]
	public static bool Wanted(StringView file, StringView key) => sWanted != null && sWanted(file, key);

	/// Returns when the editor continues: 0 to go on, 1 to step over, 2 into and 3 out.
	[CSharpExpose]
	public static int32 Stop(StringView file, int32 line, StringView values) => sStop != null ? sStop(file, line, values) : 0;
}
