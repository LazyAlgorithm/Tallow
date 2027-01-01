using System;
using System.IO;
using Tallow;

namespace Tallow.Editor;

/// Play with more than one player (the arrow beside Play): the editor hosts, and the game opens in a window of its own for
/// each other player, connected to it. The windows close when play stops.
extension EditorApp
{
	const int32 MaxExtraPlayers = 3;
	/// How many windows open beside the editor, and whether the scene's Network Session joins them to it. Kept between runs
	/// for this user (players.cfg in the editor's config folder).
	int32 mExtraPlayers = ReadExtraPlayers();
	/// While they are open: the file they watch, which is gone once they should close.
	String mPlayersFile = new .() ~ delete _;
	NetworkMode mModeBeforePlayers = .Offline;

	static void PlayersConfig(String file)
	{
		RecentProjects.GetConfigFolder(file);
		file.Append("players.cfg");
	}

	static int32 ReadExtraPlayers()
	{
		let text = scope String();
		if (File.ReadAllText(PlayersConfig(.. scope .()), text) case .Err)
			return 0;
		text.Trim();
		return Math.Clamp(SceneSerializer.ParseInt(text), 0, MaxExtraPlayers);
	}

	void DrawPlayersMenu()
	{
		if (ImGui.Button(scope $"{mExtraPlayers + 1}P"))
			ImGui.OpenPopup("Players");
		if (ImGui.IsItemHovered())
			ImGui.SetTooltip("How many players to play with");
		if (!ImGui.BeginPopup("Players"))
			return;
		for (int32 i = 0; i <= MaxExtraPlayers; i++)
		{
			if (ImGui.MenuItem(i == 0 ? "1 player" : scope:: $"{i + 1} players", null, i == mExtraPlayers))
			{
				mExtraPlayers = i;
				File.WriteAllText(PlayersConfig(.. scope .()), scope $"{i}\n").IgnoreError();
			}
		}
		ImGui.Separator();
		ImGui.TextDisabled("The editor hosts; each other player gets a window of the game,\njoined to it by the scene's Network Session. Play saves the scene\nfirst, as the windows read it from disk.");
		ImGui.EndPopup();
	}

	/// Before Play: saves the scene the other windows will open, and makes the editor the host. False: do not play.
	bool PrepareExtraPlayers()
	{
		if (mExtraPlayers == 0)
			return true;
		if (mDirty || mScene.Path.IsEmpty)
			SaveScene(false);
		if (mDirty || mScene.Path.IsEmpty)
		{
			mStatus.Set("The scene must be saved to play with more than one player.");
			return false;
		}
		mModeBeforePlayers = NetworkSession.ModeOverride;
		NetworkSession.ModeOverride = .Host;
		return true;
	}

	/// Once the editor plays (and hosts): opens the other windows.
	void OpenExtraPlayers()
	{
		if (mExtraPlayers == 0)
			return;
		if (mScene.Network == null)
			Log.Warning("This scene has no running Network Session: the other players' windows are not joined to the editor.");
		let folder = scope $"{Project.Current.Path}/build";
		Directory.CreateDirectory(folder).IgnoreError();
		mPlayersFile.Set(scope $"{folder}/players-{Platform.BfpProcess_GetCurrentId()}.txt");
		if (File.WriteAllText(mPlayersFile, "The other players' windows close when this file goes.\n") case .Err)
		{
			Log.Error(scope $"Could not write {mPlayersFile}: the other players' windows were not opened.");
			mPlayersFile.Clear();
			NetworkSession.ModeOverride = mModeBeforePlayers;
			return;
		}
		let program = Environment.GetExecutableFilePath(.. scope .());
		for (int i < mExtraPlayers)
		{
			let command = scope String();
			Terminal.Quote(program, command);
			command.Append(" --game --project ");
			Terminal.Quote(Project.Current.Path, command);
			command.Append(" --scene ");
			Terminal.Quote(mScene.Path, command);
			command.Append(" --close-with ");
			Terminal.Quote(mPlayersFile, command);
			command.Append(" --connect 127.0.0.1");
			Terminal.RunDetached(command);
		}
	}

	void CloseExtraPlayers()
	{
		if (mPlayersFile.IsEmpty)
			return;
		NetworkSession.ModeOverride = mModeBeforePlayers;
		File.Delete(mPlayersFile).IgnoreError();
		mPlayersFile.Clear();
	}
}
