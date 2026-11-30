using System;
using System.Collections;

namespace Tallow;

/// D3b1c: the shared ordered, idempotent document migration runner.
static class SceneMigrationsTest
{
	static int sFailed;
	static String sOrder = new .() ~ delete _;

	static void Check(bool ok, StringView what)
	{
		if (!ok)
		{
			sFailed++;
			Console.WriteLine(scope $"FAIL: {what}");
		}
	}

	static bool First(String text)
	{
		sOrder.Append('1');
		text.Append("<one>");
		return true;
	}

	static bool Second(String text)
	{
		sOrder.Append('2');
		text.Append("<two>");
		return true;
	}

	static bool Fails(String text)
	{
		text.Append("<partial>");
		return false;
	}

	static SceneMigrations.Migration Step(uint32 from, uint32 to, StringView name, SceneMigrations.Step apply)
	{
		SceneMigrations.Migration step = default;
		step.from = from;
		step.to = to;
		step.name = name;
		step.apply = apply;
		return step;
	}

	public static int Run()
	{
		sFailed = 0;
		sOrder.Clear();
		let error = scope String();
		let text = scope String("legacy");

		// Revisions 1 and 2 are additive envelopes: legacy, revision-1 and
		// owner-advertising revision-2 documents need no rewrite, and a newer
		// document is refused.
		Check(SceneMigrations.Run(text, 0, error) && text == "legacy", "revision 0 reads unchanged");
		error.Clear();
		Check(SceneMigrations.Run(text, 1, error) && text == "legacy", "revision 1 needs no migration");
		error.Clear();
		Check(SceneMigrations.Run(text, 2, error) && text == "legacy", "revision 2 needs no migration");
		error.Clear();
		Check(!SceneMigrations.Run(text, 3, error) && text == "legacy", "a future document revision is refused");
		Check(SceneMigrations.DocumentRevision(0) == 0 && SceneMigrations.DocumentRevision(1) == 1 &&
			SceneMigrations.DocumentRevision(2) == 2, "format majors map to data revisions");

		// Ordered steps run once each, in ascending order.
		let chain = scope List<SceneMigrations.Migration>();
		chain.Add(Step(0, 1, "one", scope => First));
		chain.Add(Step(1, 2, "two", scope => Second));
		text.Set("document"); sOrder.Clear(); error.Clear();
		Check(SceneMigrations.Run(chain, 2, text, 0, error) && sOrder == "12" && text == "document<one><two>",
			"migrations run in ascending order");
		text.Set("document"); sOrder.Clear(); error.Clear();
		Check(SceneMigrations.Run(chain, 2, text, 2, error) && sOrder.IsEmpty && text == "document",
			"a document at the target revision is not migrated again");

		// Duplicate and skipping steps are refused before the text changes.
		let duplicate = scope List<SceneMigrations.Migration>();
		duplicate.Add(Step(0, 1, "one", scope => First));
		duplicate.Add(Step(0, 1, "again", scope => Second));
		text.Set("document"); error.Clear();
		Check(!SceneMigrations.Run(duplicate, 2, text, 0, error) && text == "document", "duplicate steps are refused");
		let skipping = scope List<SceneMigrations.Migration>();
		skipping.Add(Step(0, 2, "skips", scope => First));
		text.Set("document"); error.Clear();
		Check(!SceneMigrations.Run(skipping, 2, text, 0, error) && text == "document", "a step advances exactly one revision");

		// A missing continuation and a failing step leave the document untouched.
		let incomplete = scope List<SceneMigrations.Migration>();
		incomplete.Add(Step(0, 1, "one", scope => First));
		text.Set("document"); sOrder.Clear(); error.Clear();
		// Revision 2 is additive; revision 3 has no step.
		Check(!SceneMigrations.Run(incomplete, 3, text, 0, error) && text == "document" && sOrder == "1",
			"a missing continuation refuses and restores the document");
		let failing = scope List<SceneMigrations.Migration>();
		failing.Add(Step(0, 1, "breaks", scope => Fails));
		text.Set("document"); error.Clear();
		Check(!SceneMigrations.Run(failing, 1, text, 0, error) && text == "document", "a failing step restores the document");

		// The gate every scene/prefab read path uses.
		error.Clear();
		Check(SceneMigrations.Validate(0, error) && SceneMigrations.Validate(1, error) &&
			SceneMigrations.Validate(2, error), "the load gate accepts 0, 1 and 2");
		Check(!SceneMigrations.Validate(3, error), "the load gate refuses a future revision");

		if (sFailed == 0) Console.WriteLine("D3b scene-migrations RESULT PASS");
		return sFailed == 0 ? 0 : 1;
	}
}
