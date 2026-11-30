using System;
using System.Collections;

namespace Tallow;

/// Ordered, idempotent document migrations, shared by scene, prefab, additive,
/// streamed and undo/hot-reload reads through SceneFormat.Accept. A migration
/// upgrades one data revision to the next and must be safe to run twice.
///
/// Revision 1 adds only the `format 1 0` envelope: schema-0 documents keep the
/// same grammar and gain explicit component defaults, so 0 -> 1 rewrites nothing.
/// Revision 2 advertises persisted shared physics pose ownership; it adds only
/// optional `poseowner` lines, so 1 -> 2 rewrites nothing either. A document that
/// carries an owner is written as `format 2 0`; older engines refuse that major
/// rather than ignoring the ownership. Later revisions register their steps here.
static class SceneMigrations
{
	public const uint32 Current = 2;

	public delegate bool Step(String text);

	public struct Migration
	{
		public uint32 from;
		public uint32 to;
		public StringView name;
		public Step apply;
	}

	static List<Migration> sSteps = new .() ~ delete _;

	/// Revision a document declares through its format header. Format major 1 is
	/// data revision 1; unversioned content is revision 0.
	public static uint32 DocumentRevision(int32 major) => major > 0 ? (uint32)major : 0;

	public static void Register(Migration step) => sSteps.Add(step);

	/// Runs every registered step from fromRevision to Current in ascending order.
	/// A failing step restores the caller's text, so a refused migration changes
	/// nothing. An absent step for a rewrite-free revision is not an error.
	public static bool Run(String text, uint32 fromRevision, String error) =>
		Run(sSteps, Current, text, fromRevision, error);

	/// The shared runner. Steps must advance exactly one revision; duplicates or
	/// gaps are refused before any text changes.
	public static bool Run(List<Migration> chain, uint32 target, String text, uint32 fromRevision, String error)
	{
		if (fromRevision > target)
		{
			error.Set(scope $"Document data revision {fromRevision} is newer than this engine's {target}.");
			return false;
		}
		let original = scope String(text);
		var revision = fromRevision;
		while (revision < target)
		{
			Migration step = default;
			bool found = false;
			for (let candidate in chain)
			{
				if (candidate.from != revision) continue;
				if (found)
				{
					text.Set(original);
					error.Set(scope $"Duplicate migration from document revision {revision}.");
					return false;
				}
				step = candidate;
				found = true;
			}
			if (!found)
			{
				// Revisions 1 and 2 are additive envelopes: schema-0 content and
				// revision-1 content without owners read unchanged.
				if (revision == 0 && target >= 1)
				{
					revision = 1;
					continue;
				}
				if (revision == 1 && target >= 2)
				{
					revision = 2;
					continue;
				}
				text.Set(original);
				error.Set(scope $"No migration from document revision {revision} to {revision + 1}; this engine cannot read the document.");
				return false;
			}
			if (step.to != revision + 1)
			{
				text.Set(original);
				error.Set(scope $"Migration '{step.name}' skips from revision {revision} to {step.to}; migrations must advance one revision.");
				return false;
			}
			if (!step.apply(text))
			{
				text.Set(original);
				error.Set(scope $"Migration '{step.name}' from revision {revision} failed; the document was not changed.");
				return false;
			}
			revision = step.to;
		}
		return true;
	}

	/// Load-path gate: a versioned document newer than this build, or one that
	/// needs a step this read path cannot apply, is refused before parsing.
	public static bool Validate(uint32 fromRevision, String error)
	{
		if (fromRevision > Current)
		{
			error.Set(scope $"Document data revision {fromRevision} is newer than this engine's {Current}; content was not loaded.");
			return false;
		}
		for (let step in sSteps)
			if (step.from >= fromRevision && step.from < Current)
			{
				error.Set(scope $"Document data revision {fromRevision} needs migration '{step.name}', which this read path cannot apply.");
				return false;
			}
		return true;
	}
}
