using System;
using System.Collections;
using System.IO;
using Tallow;

namespace Tallow.Editor;

/// Compiler-backed editing commands. Resolver responses are applied only to the source revision they describe.
extension EditorApp
{
	[CLink] static extern int32 tn_code_take_semantic_request(void* handle, int32* cursor);
	[CLink] static extern void tn_code_invalidate_semantics(void* handle);
	[CLink] static extern void tn_code_discard_semantic_results(void* handle, bool retry);
	[CLink] static extern void tn_code_semantic_signature(void* handle, char8* signature);
	[CLink] static extern void tn_code_semantic_types(void* handle, char8* types);
	[CLink] static extern void tn_code_semantic_tokens(void* handle, char8* tokens);
	[CLink] static extern void tn_code_semantic_hint(void* handle, int32 cursor, char8* hint);
	[CLink] static extern int32 tn_code_cursor_byte(void* handle);
	[CLink] static extern int32 tn_code_take_reference_request(void* handle);
	[CLink] static extern void tn_code_reference_highlights(void* handle, int32 selectedEnd, char8* references);
	[CLink] static extern void tn_code_retry_reference_request(void* handle, int32 selectedEnd);
	[CLink] static extern void tn_code_semantic_results(void* handle, char8* words);
	[CLink] static extern void tn_code_goto_byte(void* handle, int32 offset);
	[CLink] static extern void tn_code_replace_text(void* handle, char8* text);

	ScriptSemantic mSemantic = new .() ~ delete _;
	String mSemanticObserved = new .() ~ delete _;
	String mSemanticObservedPath = new .() ~ delete _;
	String mSemanticHint = new .() ~ delete _;
	float mSemanticChangedAt;
	bool mSemanticNeedsCheck;
	float mSemanticWorkerFailedAt;
	int mSemanticApiRevision;
	bool mRenameOpen;
	bool mOpenSymbolRenamePopup;
	bool mSymbolInfoRequested;
	bool mSymbolInfoOpen;
	bool mRenamePreview;
	String mSymbolNewName = new .() ~ delete _;
	String mSymbolRenameName = new .() ~ delete _;
	List<ScriptSymbolReference> mSymbolReferences = new .() ~ delete _;
	int mScriptDiagnosticClearVersion;
	HashSet<String> mPublishedScriptDiagnostics = new .() ~ DeleteContainerAndItems!(_);
	List<ScriptSourceSnapshot> mRenameUndo = new .() ~ DeleteContainerAndItems!(_);

	ScriptDocument FindScript(StringView path)
	{
		let canonical = scope String();
		ScriptSemantic.CanonicalPath(path, canonical);
		for (let document in mScripts)
		{
			if (Path.Equals(document.path, canonical, .Lenient))
				return document;
		}
		return null;
	}

	bool ReadScriptSource(StringView path, String output)
	{
		if (let document = FindScript(path))
		{
			output.Set(StringView(tn_code_get_text(document.handle)));
			return true;
		}
		return File.ReadAllText(path, output, true) case .Ok;
	}

	bool SemanticSourcesCurrent()
	{
		let text = scope String();
		for (let source in mSemantic.sources)
		{
			text.Clear();
			if (!ReadScriptSource(source.path, text) || text != source.text)
				return false;
		}
		return true;
	}

	void RequestSemantic(ScriptDocument document, StringView operation, int cursor = -1)
	{
		if (document == null || (!document.path.EndsWith(".cs") && !document.path.EndsWith(".bf")) || mSemantic.running)
			return;
		let projectSource = ScriptMayEdit(document.path) && ScriptInside(document.path, scope $"{Project.Current.Path}/src");
		let engineSource = EngineApiSource(document.path) || EngineBeefSource(document.path);
		if (!projectSource && !engineSource)
			return;
		if (engineSource && operation != "definition" && operation != "symbol" && operation != "highlight")
			return;
		ClearAndDeleteItems!(mSemantic.sources);
		if ((operation == "rename" || operation == "references") && !mSemantic.AddFolder(scope $"{Project.Current.Path}/src", document.path.EndsWith(".cs") ? ".cs" : ".bf"))
		{
			mSemantic.status.Set("Could not snapshot all project scripts for rename.");
			return;
		}
		for (let open in mScripts)
		{
			if (open.path.EndsWith(document.path.EndsWith(".cs") ? ".cs" : ".bf") &&
				ScriptInside(open.path, scope $"{Project.Current.Path}/src"))
				mSemantic.Add(open.path, StringView(tn_code_get_text(open.handle)));
		}
		if (!mSemantic.Start(operation, document.path, cursor < 0 ? tn_code_cursor_byte(document.handle) : cursor, mSymbolNewName))
			mSemantic.status.Set("Could not start language service.");
		if (operation == "diagnostics")
			mSemanticNeedsCheck = false;
	}

	/// Compiler warnings and the engine's prediction warnings both use the current, possibly unsaved, source.
	void AddSnapshotDeterminismWarnings()
	{
		for (let source in mSemantic.sources)
		{
			List<ScriptDeterminism.Warning> warnings = scope .();
			if (!source.path.EndsWith(".bf"))
				continue; // A language-aware C# determinism analyzer will be added separately.
			ScriptDeterminism.Check(source.text, warnings);
			for (let warning in warnings)
			{
				let problem = new ScriptProblem();
				problem.file.Set(source.path);
				problem.line = (int32)warning.line;
				problem.kind = .Determinism;
				problem.message.Set(warning.message);
				delete warning.message;
				mProblems.Add(problem);
			}
		}
	}

	/// A complete check replaces editor squiggles; partial semantic queries preserve the last full snapshot.
	/// Only compiler errors (and service failures) go to the Console. Other diagnostics stay in the code pane.
	void PublishScriptDiagnostics(bool complete = true)
	{
		if (mScriptDiagnosticClearVersion != Log.ClearVersion)
		{
			ClearAndDeleteItems!(mPublishedScriptDiagnostics);
			mScriptDiagnosticClearVersion = Log.ClearVersion;
		}
		if (complete)
		{
			ClearAndDeleteItems!(mDisplayedScriptProblems);
			for (let problem in mProblems)
				mDisplayedScriptProblems.Add(problem);
			mProblems.Clear();
			RefreshScriptDiagnostics();
		}
		let active = new HashSet<String>();
		if (!complete)
		{
			for (let key in mPublishedScriptDiagnostics)
				active.Add(new String(key));
		}
		let problems = complete ? mDisplayedScriptProblems : mProblems;
		for (let problem in problems)
		{
			if (!problem.isError)
				continue;
			let message = problem.inGraph ? scope String()..AppendF("{}: {}", problem.file, problem.message) :
				problem.line < 0 ? scope String(problem.message) : scope String()..AppendF("{}({}): {}", problem.file, problem.line + 1, problem.message);
			let key = scope $"error {message}";
			if (active.Contains(key))
				continue;
			if (!mPublishedScriptDiagnostics.Contains(key))
				Log.Add(.Error, message, problem.file, problem.line);
			active.Add(new String(key));
		}
		DeleteContainerAndItems!(mPublishedScriptDiagnostics);
		mPublishedScriptDiagnostics = active;
		ClearAndDeleteItems!(mProblems);
	}

	void CollectSemantic()
	{
		if (!mSemantic.Collect())
			return;
		let document = FindScript(mSemantic.path);
		if (!SemanticSourcesCurrent())
		{
			if (document != null && mSemantic.operation == "completion")
				tn_code_discard_semantic_results(document.handle, document == mActiveScript);
			if (document != null && mSemantic.operation == "highlight")
				tn_code_retry_reference_request(document.handle, (int32)mSemantic.cursor);
			mSemantic.status.Set("Source changed; requesting fresh diagnostics.");
			mSemanticNeedsCheck = true;
			return;
		}
		let suggestions = scope String();
		let signatures = scope String();
		let types = scope String();
		let tokens = scope String();
		let highlighted = scope String();
		if (mSemantic.operation == "symbol")
			mSemanticHint.Clear();
		mSymbolReferences.Clear();
		ClearAndDeleteItems!(mProblems);
		bool failed = false;
		for (let line in mSemantic.result.Split('\n'))
		{
			List<StringView> fields = scope .();
			for (let field in line.Split('\t'))
				fields.Add(field);
			if (fields.Count < 2)
				continue;
			switch (fields[0])
			{
			case "error":
				failed = true;
				mSemanticWorkerFailedAt = Time.RealTime;
				mSemantic.status.Set("Compiler: see Console for details.");
				let problem = new ScriptProblem();
				problem.file.Set(mSemantic.path);
				problem.message.Set(fields[1]);
				problem.isError = true;
				problem.line = -1;
				mProblems.Add(problem);
			case "completion":
				suggestions.Append(fields[1]);
				suggestions.Append('\n');
			case "completion-more":
				// The service sent only its best items; the code widget asks again as the word grows.
				suggestions.Append("\x01more\n");
			case "type":
				types.Append(fields[1]);
				types.Append('\n');
			case "token":
				// The open file's names coloured by what they are: line, column, kind, name.
				if (fields.Count >= 5)
					tokens.AppendF("{}\t{}\t{}\t{}\n", fields[1], fields[2], fields[3], fields[4]);
			case "signature","info":
				if (mSemantic.operation == "symbol" && mSemanticHint.Length < 4000)
					mSemanticHint.AppendF("{}\n", fields[1]);
				// A completion list shows the call's signature in its header; typing "(" or "," asks for it alone
				// (every overload, the argument at the caret marked), drawn above the line.
				if (fields[0] == "signature" && (mSemantic.operation == "completion" || mSemantic.operation == "signature") &&
					signatures.Length < 4000)
					signatures.AppendF("{}\n", fields[1]);
			case "definition":
				if (fields.Count >= 4 && mSemantic.operation == "definition")
					OpenScript(fields[1], (int32)SceneSerializer.ParseInt(fields[2]));
			case "diagnostic":
				if (fields.Count >= 6)
				{
					let problem = new ScriptProblem();
					problem.file.Set(fields[1]);
					problem.line = (int32)SceneSerializer.ParseInt(fields[2]);
					problem.column = (int32)SceneSerializer.ParseInt(fields[3]);
					problem.isError = fields[4] == "error";
					problem.message.Set(fields[5]);
					// Roslyn emits optional exact Tallow categories in field 7.
					// Preserve the editor's original cyan (performance), purple
					// (network/determinism), red (errors), amber (compiler) colors.
					if (!problem.isError && fields.Count >= 7 && fields[6] == "determinism")
						problem.kind = .Determinism;
					else if (!problem.isError && fields.Count >= 7 && fields[6] == "optimization")
						problem.kind = .Optimization;
					else if (!problem.isError && IsOptimizationWarning(problem.message))
						problem.kind = .Optimization;
					mProblems.Add(problem);
				}
			case "reference":
				if (fields.Count >= 5)
				{
					let start = SceneSerializer.ParseInt(fields[2]);
					let length = SceneSerializer.ParseInt(fields[3]);
					if (mSemantic.operation == "references")
						AddFoundReference(fields[1], start, length, fields[4]);
					else if (mSemantic.operation == "highlight")
					{
						if (document != null && Path.Equals(fields[1], document.path, .Lenient))
						{
							let source = StringView(tn_code_get_text(document.handle));
							if (start < 0 || length <= 0 || start + length > source.Length || source.Substring(start, length) != fields[4])
								failed = true;
							else
								highlighted.AppendF("{}\t{}\n", start, length);
						}
					}
					else
					{
						let index = mSemantic.Find(fields[1]);
						if (index < 0 || start < 0 || length <= 0 || start + length > mSemantic.sources[index].text.Length || mSemantic.sources[index].text.Substring(start, length) != fields[4])
							failed = true;
						else
							mSymbolReferences.Add(.() { file = index, start = start, length = length });
					}
				}
			}
		}
		// Use the compiler's engine/game type names in the C# colorizer.
		// Each open document has its own palette, preventing stale names
		// between projects or script revisions.
		if (!failed)
		{
			for (let openScript in mScripts)
			{
				if (openScript.path.EndsWith(".cs", .OrdinalIgnoreCase))
					tn_code_semantic_types(openScript.handle, types.CStr());
			}
		}
		if (!failed && document != null && mSemantic.operation == "diagnostics")
			tn_code_semantic_tokens(document.handle, tokens.CStr());
		if (mSemantic.operation == "diagnostics")
			AddSnapshotDeterminismWarnings();
		PublishScriptDiagnostics(mSemantic.operation == "diagnostics");
		if (document != null && mSemantic.operation == "completion")
		{
			if (tn_code_cursor_byte(document.handle) == mSemantic.cursor)
				tn_code_semantic_results(document.handle, failed ? "" : suggestions.CStr());
			else
				tn_code_discard_semantic_results(document.handle, document == mActiveScript);
		}
		if (document != null && !signatures.IsEmpty && tn_code_cursor_byte(document.handle) == mSemantic.cursor)
			tn_code_semantic_signature(document.handle, signatures.CStr());
		if (document != null && mSemantic.operation == "symbol")
		{
			tn_code_semantic_hint(document.handle, (int32)mSemantic.cursor, mSemanticHint.CStr());
			mSymbolInfoOpen = mSymbolInfoRequested;
			mSymbolInfoRequested = false;
		}
		if (!failed && document != null && mSemantic.operation == "highlight")
			tn_code_reference_highlights(document.handle, (int32)mSemantic.cursor, highlighted.CStr());
		if (mSemantic.operation == "references")
			FinishFoundReferences(failed);
		if (mSemantic.operation == "rename")
		{
			mRenamePreview = !failed && !mSymbolReferences.IsEmpty && mSymbolNewName == mSemantic.renameName;
			mSymbolRenameName.Set(mSemantic.renameName);
			if (!mRenamePreview)
				mSemantic.status.Set("Rename could not be validated. See diagnostics; no files were changed.");
		}
	}

	void UpdateSemantic(ScriptDocument document)
	{
		if (!document.path.EndsWith(".cs") && !document.path.EndsWith(".bf"))
			return;
		if (!ScriptMayResolve(document.path))
			return;
		if (mSemanticApiRevision != ApiIndex.Revision)
		{
			mSemanticApiRevision = ApiIndex.Revision;
			for (let open in mScripts)
				tn_code_invalidate_semantics(open.handle);
		}
		let text = StringView(tn_code_get_text(document.handle));
		if (mSemanticObserved != text || mSemanticObservedPath != document.path)
		{
			for (let open in mScripts)
			{
				if (open != document)
					tn_code_invalidate_semantics(open.handle);
			}
			mSemanticObserved.Set(text);
			mSemanticObservedPath.Set(document.path);
			// Old squiggles refer to an earlier source revision: do not show misleading locations.
			tn_code_clear_diagnostics(document.handle);
			mSemanticChangedAt = Time.RealTime;
			mSemanticNeedsCheck = true;
		}
		// Avoid launching a failing .NET worker on every keystroke.
		// Retry automatically after a short interval (e.g. after SDK installation).
		if (mSemantic.running || mRenameOpen ||
			(mSemanticWorkerFailedAt > 0 && Time.RealTime - mSemanticWorkerFailedAt < 10.0f))
			return;
		int32 cursor = 0;
		let request = tn_code_take_semantic_request(document.handle, &cursor);
		let held = scope String();
		if (request == 2 && HeldValueAt(StringView(tn_code_get_text(document.handle)), cursor, held))
			tn_code_semantic_hint(document.handle, cursor, held.CStr());
		else if (request == 6 && !document.readOnly)
			BeginScriptSymbolRename();
		else if (request == 7)
			FindScriptReferences(document, cursor);
		else if (request == 5)
		{
			mSymbolInfoRequested = true;
			RequestSemantic(document, "symbol", cursor);
		}
		else if (request != 0)
			RequestSemantic(document, request == 4 ? "definition" : (request == 2 ? "symbol" : (request == 3 ? "signature" : "completion")), cursor);
		else
		{
			let selectedEnd = tn_code_take_reference_request(document.handle);
			if (selectedEnd >= 0)
				RequestSemantic(document, "highlight", selectedEnd);
			else if (mSemanticNeedsCheck && ScriptMayEdit(document.path) && Time.RealTime - mSemanticChangedAt > 1.5f)
				RequestSemantic(document, "diagnostics");
		}
	}

	void BeginScriptSymbolRename()
	{
		mRenameOpen = true;
		mRenamePreview = false;
		mSymbolNewName.Clear();
		mOpenSymbolRenamePopup = true;
	}

	/// F2/F12 and the semantic popups stay active without dedicating a toolbar
	/// row to them. The right-click menu in the native code widget feeds the
	/// same semantic request path.
	void DrawSemanticTools(ScriptDocument document)
	{
		bool ready = document != null && ScriptMayResolve(document.path) && !mSemantic.running;
		if (ready && mScriptsFocused && ImGui.IsKeyPressed(ImGui.Key.F12))
		{
			if (ImGui.IsKeyDown(ImGui.Key.LeftShift) || ImGui.IsKeyDown(532)) // 532: right shift
				FindScriptReferences(document);
			else
				RequestSemantic(document, "definition");
		}
		if (ready && !document.readOnly && mScriptsFocused && ImGui.IsKeyPressed(ImGui.Key.F2))
			BeginScriptSymbolRename();
		if (mOpenSymbolRenamePopup)
		{
			ImGui.OpenPopup("Rename Symbol Across Project");
			mOpenSymbolRenamePopup = false;
		}
		if (mSymbolInfoOpen)
		{
			ImGui.OpenPopup("Symbol Information");
			mSymbolInfoOpen = false;
		}
		if (ImGui.BeginPopup("Symbol Information"))
		{
			ImGui.Text(mSemanticHint.IsEmpty ? "No symbol information at the cursor." : (StringView)mSemanticHint);
			ImGui.EndPopup();
		}
		DrawSymbolRename(document);
	}
}
