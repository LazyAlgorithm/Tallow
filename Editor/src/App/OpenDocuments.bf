using System;
using System.Collections;
using System.IO;
using Tallow;

namespace Tallow.Editor;

/// The scripts and the graph left open when the editor closed are open again when it next starts, for this user and
/// project (documents5_<project>.txt beside the saved layout).
extension EditorApp
{
	bool mDocumentsReopened;
	/// How many of the open scripts were opened that way: they do not come in front of the Scene view.
	int mScriptsReopened;
	String mDocumentsSaved = new .() ~ delete _;

	void OpenDocumentsFile(String file)
	{
		OpenWindowsFile(file);
		file.Replace("windows5_", "documents5_");
	}

	/// Reopens the documents once the editor is up, then writes which are open whenever that changes.
	void UpdateOpenDocuments()
	{
		if (!mDocumentsReopened)
		{
			if (Time.FrameCount < 2)
				return;
			mDocumentsReopened = true;
			ReopenDocuments();
		}
		if (Time.FrameCount % 30 != 0)
			return;
		let text = scope String();
		for (let document in mScripts)
			text.AppendF("script {}\n", document.path);
		if (mActiveScript != null)
			text.AppendF("active {}\n", mActiveScript.path);
		if (mGraph != null)
			text.AppendF("graph {}\n", mGraphPath);
		if (text == mDocumentsSaved)
			return;
		mDocumentsSaved.Set(text);
		File.WriteAllText(OpenDocumentsFile(.. scope .()), text).IgnoreError();
	}

	void ReopenDocuments()
	{
		if (File.ReadAllText(OpenDocumentsFile(.. scope .()), mDocumentsSaved) case .Err)
			return;
		// Whether the windows are open, and where, is the layout's to say; one asked for on the command line stays in front.
		let showScripts = mShowScripts, showGraph = mShowGraph, dockScripts = mDockScripts, dockGraph = mDockGraph, focusScripts = mFocusScripts;
		let front = mSelectScript;
		let already = mScripts.Count;
		ScriptDocument active = null;
		for (let line in mDocumentsSaved.Split('\n'))
		{
			let space = line.IndexOf(' ');
			if (space < 0)
				continue;
			let path = line.Substring(space + 1);
			if (!File.Exists(path))
				continue;
			switch (line.Substring(0, space))
			{
			case "script":
				OpenScript(path);
			case "active":
				for (let document in mScripts)
				{
					if (document.path == path)
						active = document;
				}
			case "graph":
				if (mGraph == null && mPendingGraph.IsEmpty)
				{
					OpenGraph(path);
					mGraphFocus = false;
					mGraphOpenedAtStart = true;
				}
			}
		}
		if (already == 0)
			mScriptsReopened = mScripts.Count;
		mSelectScript = front ?? active;
		mShowScripts = showScripts;
		mShowGraph = showGraph;
		mDockScripts = dockScripts;
		mDockGraph = dockGraph;
		mFocusScripts = focusScripts;
	}
}
