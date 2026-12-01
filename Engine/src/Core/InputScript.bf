using System;
using System.Collections;
using System.IO;

namespace Tallow;

/// Keys and controller buttons pressed at given frames, for automated runs (--input-script <file>). One change per
/// line, in frame order; blank lines and lines starting with # are skipped:
///
///   100 key D down            a KeyCode name
///   110 pad South up          a GamepadButton name, on pretend controller 0
///
/// The real keyboard, mouse and first controller are ignored while a script is loaded. A change made at frame N is
/// "pressed this frame" in frame N.
class InputScript
{
	struct Change
	{
		public int64 frame;
		public bool pad;
		public int32 code;
		public bool down;
	}

	List<Change> mChanges = new .() ~ delete _;
	int mNext;

	/// Reads a script. On failure `error` names the line.
	public bool Load(StringView path, String error)
	{
		let text = scope String();
		if (File.ReadAllText(path, text) case .Err)
		{
			error.AppendF("Could not read {}.", path);
			return false;
		}
		int number = 0;
		for (var line in text.Split('\n'))
		{
			number++;
			line.Trim();
			if (line.IsEmpty || line.StartsWith('#'))
				continue;
			let words = scope List<StringView>();
			for (let word in line.Split(' ', .RemoveEmptyEntries))
				words.Add(word);
			Change change = default;
			bool ok = words.Count == 4 && (words[1] == "key" || words[1] == "pad") && (words[3] == "down" || words[3] == "up");
			if (ok && int64.Parse(words[0]) case .Ok(let frame))
				change.frame = frame;
			else
				ok = false;
			if (ok)
			{
				change.pad = words[1] == "pad";
				change.down = words[3] == "down";
				if (change.pad && Enum.Parse<GamepadButton>(words[2], true) case .Ok(let button) && button != .Count)
					change.code = (int32)button;
				else if (!change.pad && Enum.Parse<KeyCode>(words[2], true) case .Ok(let key))
					change.code = (int32)key;
				else
					ok = false;
			}
			if (!ok || change.frame < 1 || (!mChanges.IsEmpty && change.frame < mChanges.Back.frame))
			{
				error.AppendF("{} line {}: expected '<frame> key|pad <name> down|up' in frame order.", path, number);
				return false;
			}
			mChanges.Add(change);
		}
		return true;
	}

	/// Takes over input from the real devices. Call once, before the first frame.
	public void Begin()
	{
		Input.SimulateOnly = true;
		Gamepad.Simulate();
	}

	/// Makes the changes due by `frame`. Call after input was polled (or SimulateStep), then Input.SimulateEnd.
	public void Apply(int64 frame)
	{
		while (mNext < mChanges.Count && mChanges[mNext].frame <= frame)
		{
			let change = mChanges[mNext++];
			if (change.pad)
				Gamepad.SimulateButton((GamepadButton)change.code, change.down);
			else
				Input.SimulateKey((KeyCode)change.code, change.down);
		}
	}
}
