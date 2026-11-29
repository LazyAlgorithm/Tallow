using System;

namespace Tallow;

/// Atomic replacement of a single scene/prefab document, after format preflight.
static class SceneDocumentFile
{
	public static bool Write(StringView path, StringView text)
	{
		if (path.Contains('\0'))
		{
			Log.Error("Scene/prefab save refused: the path contains an embedded NUL.");
			return false;
		}
		return AtomicFile.Write(path, text, "scene/prefab document");
	}
}
