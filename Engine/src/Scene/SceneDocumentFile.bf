using System;

namespace Tallow;

/// Atomic replacement of a single scene/prefab document, after format preflight.
static class SceneDocumentFile
{
	[CLink] static extern int32 tn_atomic_file_write(char8* path, char8* data, int64 size);

	public static bool Write(StringView path, StringView text)
	{
		if (path.Contains('\0'))
		{
			Log.Error("Scene/prefab save refused: the path contains an embedded NUL.");
			return false;
		}
		if (tn_atomic_file_write(path.ToScopeCStr!(), text.Ptr, text.Length) == 0)
		{
			Log.Error(scope $"Could not atomically replace scene/prefab document {path}; the destination was not replaced.");
			return false;
		}
		return true;
	}
}
