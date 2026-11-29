using System;
using System.Collections;
using System.IO;

namespace Tallow;

/// Whole-world save transaction. Every streamed-world destination that a save will write or
/// remove is copied to a private backup folder first, then an atomically replaced journal is
/// published beside the main document before any destination changes. A failed save restores
/// every destination; a killed process restores on the next preflight/open. Only after every
/// cell, stand-in and the main document are written is the journal marked committed, after
/// which retained backups are discarded. Individual documents still use the atomic helper, so
/// readers never see a half-written document; this adds world-wide rollback/cleanup around it.
/// It is not a cross-process lock: concurrent writers still race and the last writer wins.
class WorldSaveTransaction
{
	public class SavedFile
	{
		public String path = new .() ~ delete _;
		public bool existed;
	}

	String mMain = new .() ~ delete _;
	String mFolder = new .() ~ delete _;
	String mBackup = new .() ~ delete _;
	String mJournal = new .() ~ delete _;
	bool mHadFolder;
	bool mBegun;
	List<SavedFile> mFiles = new .() ~ DeleteContainerAndItems!(_);

	public static void JournalPath(StringView mainPath, String outPath)
	{
		outPath.Append(mainPath);
		outPath.Append(".tallow-save-journal");
	}

	static void BackupPrefix(StringView mainPath, String outPath)
	{
		outPath.Append(mainPath);
		outPath.Append(".tallow-save-backup-");
	}

	public this(StringView mainPath, StringView folder)
	{
		mMain.Set(mainPath);
		mFolder.Set(folder);
		JournalPath(mainPath, mJournal);
	}

	public ~this() { }

	/// Records a destination the save will write or remove. Call before Begin.
	public void Add(StringView path)
	{
		let file = new SavedFile();
		file.path.Set(path);
		mFiles.Add(file);
	}

	/// Copies existing destinations to a unique backup folder and publishes the prepared journal.
	/// Returns false without touching any destination if the backup cannot be made.
	public bool Begin()
	{
		mHadFolder = Directory.Exists(mFolder);
		uint32 stamp = Environment.TickCount;
		bool created = false;
		for (int attempt < 1000)
		{
			mBackup.Clear();
			BackupPrefix(mMain, mBackup);
			mBackup.AppendF("{}-{}", stamp, attempt);
			if (Directory.Exists(mBackup) || File.Exists(mBackup))
				continue;
			if (Directory.CreateDirectory(mBackup) case .Err)
				break;
			created = true;
			break;
		}
		if (!created)
		{
			Log.Error(scope $"Streamed world save failed: could not create a backup folder for {mMain}.");
			return false;
		}
		for (int i < mFiles.Count)
		{
			let file = mFiles[i];
			file.existed = File.Exists(file.path);
			if (!file.existed) continue;
			let copy = scope $"{mBackup}/{i}";
			if (File.Copy(file.path, copy, true) case .Err)
			{
				Log.Error(scope $"Streamed world save failed: could not retain {file.path} for rollback.");
				DiscardBackups();
				return false;
			}
		}
		let text = scope String();
		WriteJournal(text, "prepared");
		if (!SceneDocumentFile.Write(mJournal, text))
		{
			Log.Error(scope $"Streamed world save failed: could not record the save transaction for {mMain}.");
			DiscardBackups();
			return false;
		}
		mBegun = true;
		return true;
	}

	/// Marks the world save committed, then discards retained backups. A failed journal write
	/// leaves the prepared journal in place so the caller can roll back.
	public bool Commit()
	{
		if (!mBegun) return false;
		let text = scope String();
		WriteJournal(text, "committed");
		if (!SceneDocumentFile.Write(mJournal, text)) return false;
		mBegun = false;
		DiscardBackups();
		return true;
	}

	/// Restores every destination from the retained backup, removes files that were absent, and
	/// discards the journal and backups when complete. A failed restoration keeps them so the
	/// next open/save can retry.
	public bool Rollback()
	{
		if (!mBegun) return false;
		mBegun = false;
		return Restore(mBackup, mJournal, mFolder, mHadFolder, mFiles);
	}

	void WriteJournal(String text, StringView state)
	{
		text.Append("tallow-save-journal 1\n");
		text.AppendF("state {}\n", state);
		text.AppendF("folder {}\n", mFolder);
		text.AppendF("hadfolder {}\n", mHadFolder ? 1 : 0);
		text.AppendF("backup {}\n", mBackup);
		for (int i < mFiles.Count)
			text.AppendF("item {} {}\n", mFiles[i].existed ? 1 : 0, mFiles[i].path);
	}

	void DiscardBackups()
	{
		// The journal is the recovery marker; remove it first so a leftover backup cannot
		// roll a committed save back. If it cannot go, keep the backup for a later retry.
		if (File.Exists(mJournal) && File.Delete(mJournal) case .Err)
		{
			Log.Error(scope $"Streamed world save cleanup failed: could not remove {mJournal}.");
			return;
		}
		if (Directory.Exists(mBackup) && Directory.DelTree(mBackup) case .Err)
			Log.Error(scope $"Streamed world save cleanup failed: could not remove {mBackup}.");
	}

	/// Completes or rolls back a save interrupted by process termination. Must run before the
	/// main document is read or written. Also removes orphaned backups left before a journal
	/// was published.
	public static bool Recover(StringView mainPath)
	{
		let journal = scope String();
		JournalPath(mainPath, journal);
		if (!File.Exists(journal))
			return CleanupOrphans(mainPath);
		let text = scope String();
		if (File.ReadAllText(journal, text, true) case .Err)
		{
			Log.Error(scope $"Streamed world recovery failed: could not read {journal}.");
			return false;
		}
		let state = scope String();
		let backup = scope String();
		let folder = scope String();
		bool hadFolder = false;
		List<SavedFile> files = scope .();
		defer { for (let file in files) delete file; }
		bool malformed = false;
		for (var line in text.Split('\n'))
		{
			line.Trim();
			if (line.StartsWith("state ")) state.Set(line.Substring(6));
			else if (line.StartsWith("folder ")) folder.Set(line.Substring(7));
			else if (line.StartsWith("hadfolder ")) hadFolder = line.Substring(10) == "1";
			else if (line.StartsWith("backup ")) backup.Set(line.Substring(7));
			else if (line.StartsWith("item "))
			{
				let rest = line.Substring(5);
				int space = rest.IndexOf(' ');
				if (space <= 0) { malformed = true; break; }
				let file = new SavedFile();
				file.existed = rest.Substring(0, space) == "1";
				file.path.Set(rest.Substring(space + 1));
				files.Add(file);
			}
		}
		if (malformed || backup.IsEmpty || state.IsEmpty)
		{
			Log.Error(scope $"Streamed world recovery refused: malformed transaction journal {journal} retained.");
			return false;
		}
		if (state == "committed")
		{
			// The main document and every cell were published before this marker.
			if (File.Delete(journal) case .Err)
			{
				Log.Error(scope $"Streamed world recovery cleanup failed: could not remove {journal}.");
				return false;
			}
			if (Directory.Exists(backup) && Directory.DelTree(backup) case .Err)
				Log.Error(scope $"Streamed world recovery cleanup failed: could not remove {backup}.");
			return true;
		}
		if (state != "prepared")
		{
			Log.Error(scope $"Streamed world recovery refused: unknown transaction state in {journal}.");
			return false;
		}
		return Restore(backup, journal, folder, hadFolder, files);
	}

	static bool Restore(StringView backup, StringView journal, StringView folder, bool hadFolder, List<SavedFile> files)
	{
		bool ok = true;
		for (int i < files.Count)
		{
			let file = files[i];
			if (file.existed)
			{
				let source = scope $"{backup}/{i}";
				let bytes = scope List<uint8>();
				if (File.ReadAll(source, bytes) case .Err)
				{
					Log.Error(scope $"Streamed world rollback failed: missing backup for {file.path}.");
					ok = false;
					continue;
				}
				if (!SceneDocumentFile.Write(file.path, StringView((char8*)bytes.Ptr, bytes.Count)))
					ok = false;
			}
			else if (File.Exists(file.path) && File.Delete(file.path) case .Err)
			{
				Log.Error(scope $"Streamed world rollback failed: could not remove {file.path}.");
				ok = false;
			}
		}
		if (!hadFolder && !folder.IsEmpty && Directory.Exists(folder))
			Directory.Delete(folder).IgnoreError();
		if (!ok)
		{
			Log.Error(scope $"Streamed world rollback incomplete; retained {journal} and {backup} for recovery.");
			return false;
		}
		// Recovery marker first: once it is gone a leftover backup is only an orphan.
		if (File.Delete(journal) case .Err)
		{
			Log.Error(scope $"Streamed world rollback cleanup failed: could not remove {journal}.");
			return false;
		}
		Directory.DelTree(backup).IgnoreError();
		return true;
	}

	static bool CleanupOrphans(StringView mainPath)
	{
		let parent = scope String();
		Path.GetDirectoryPath(mainPath, parent).IgnoreError();
		let prefix = scope String();
		Path.GetFileName(mainPath, prefix);
		prefix.Append(".tallow-save-backup-");
		let search = scope String();
		search.Set(parent.IsEmpty ? "." : parent);
		if (!Directory.Exists(search)) return true;
		for (let entry in Directory.Enumerate(search))
		{
			let name = scope String();
			entry.GetFileName(name);
			if (!name.StartsWith(prefix)) continue;
			let path = scope String();
			entry.GetFilePath(path);
			if (Directory.Exists(path)) Directory.DelTree(path).IgnoreError();
			else File.Delete(path).IgnoreError();
		}
		return true;
	}
}
