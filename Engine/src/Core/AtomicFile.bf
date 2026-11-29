using System;

namespace Tallow;

/// Single-file atomic replacement shared by scene/prefab documents and project
/// settings: native/tallow_atomic_file.c writes an exclusive temporary beside
/// the destination and replaces it with one OS rename. The original is never
/// truncated first. This is not power-loss durability: the directory is not
/// fsynced, and a killed process can leave a `.tallow-save-*` temporary.
static class AtomicFile
{
	[CLink] static extern int32 tn_atomic_file_write(char8* path, char8* data, int64 size);

	/// description names the document kind in diagnostics ("scene/prefab document").
	public static bool Write(StringView path, StringView text, StringView description)
	{
		if (path.Contains('\0'))
		{
			Log.Error(scope $"Could not atomically replace {description}: the path contains an embedded NUL.");
			return false;
		}
		if (tn_atomic_file_write(path.ToScopeCStr!(), text.Ptr, text.Length) == 0)
		{
			Log.Error(scope $"Could not atomically replace {description} {path}; the destination was not replaced.");
			return false;
		}
		return true;
	}
}
