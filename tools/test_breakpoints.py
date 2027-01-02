#!/usr/bin/env python3
"""The editor's build still compiles a script with a breakpoint on every one of its lines, and keeps its line numbers."""
from pathlib import Path
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent
TOOL = next(iter(sorted((ROOT / 'Managed/Tallow.Build/bin').rglob('Tallow.Build.dll'))), None)
SCRIPT = '''using System.Runtime.CompilerServices;
using Tallow;
namespace Game;
public partial class Odd(int first) : Script
{
    private int _count = 3;
    public int Twice => _count * 2;
    public int Both { get => _count; set => _count = value; }
    public int this[int i] => i + _count;
    public ref int Ref => ref _count;
    public int Throws => throw new NotSupportedException();
    public int First() { return first; }
    public Odd() : this(1) { _count = 2; }
    public override void Start() => Loop(ref _count, out _, stackalloc int[2]);
    private static void Loop(ref int a, out int b, ReadOnlySpan<int> span)
    {
        int unset;
        b = 2;
        if (a > 1) b++;
        else if (a > 0) b--;
        else
            b = 0;
        foreach (int item in span)
            if (item > 0) break;
        for (int i = 0; i < 2; i++) b += i;
        switch (b)
        {
            case 1: b = 4; break;
            default:
                unset = 1;
                b = unset;
                break;
        }
        int Inner(int x) => x + 1;
        static int Plain(int @class) { return @class; }
        int c = b;
        Func<int, int> f = x => x + c, g = static x =>
        {
            return x;
        };
        b = Inner(Plain(f(g(1))));
        do { b--; } while (b > 0);

        using var stream = new MemoryStream();
        label: if (b < 0) goto label;
        lock (f) { b = 1; }
        try { b = int.Parse("1"); } catch (Exception e) when (e is FormatException) { b = 0; } finally { c = 2; }
    }
    private async Task Wait() => await Task.Yield();
    private async Task<int> Get() { await Wait(); return await Task.FromResult(_count); }
    private IEnumerable<int> Count() { yield return 1; yield return _count; }
    private T Same<T>(T value) where T : allows ref struct { return value; }
    private static int Line([CallerLineNumber] int line = 0) => line;
    public static readonly int Here = Line();
    public struct Small { public int A; public Small(int a) { A = a; } public int Get() { var self = A; return self; } }
    public ref struct View { public Span<int> Items; public int Get() { return Items.Length; } }
}
'''

if TOOL is None:
    sys.exit('Build the engine first (tools/build.py).')
with tempfile.TemporaryDirectory() as folder:
    project = Path(folder)
    (project / 'src').mkdir()
    (project / '.tallow-csharp').mkdir()
    (project / 'project.tallow').write_text('name = Test\n')
    (project / 'src/Odd.cs').write_text(SCRIPT)
    lines = len(SCRIPT.splitlines())
    (project / '.tallow-csharp/breakpoints.txt').write_text(''.join(f'Odd.cs\t{n + 1}\n' for n in range(lines)))

    def build(*more):
        return subprocess.run(['dotnet', TOOL, '--project', project, '--engine-root', ROOT, *more],
                              capture_output=True, text=True, timeout=150)

    result = build('--breakpoints')
    errors = sorted(set(re.findall(r'Odd\.cs\(.*?error.*?(?= \[)', result.stdout)))
    assert result.returncode == 0, '\n'.join(errors) or result.stdout + result.stderr
    copy = (project / '.tallow-csharp/generated/Breakpoints/Odd.cs').read_text()
    assert copy.count('Breakpoint.On(') >= 35, copy.count('Breakpoint.On(')
    # Every other statement is a place to step to.
    assert copy.count('Breakpoint.Hit(') > copy.count('Breakpoint.On(') and 'goes over' not in result.stdout, result.stdout
    # Two lines before the first: the pragma and the #line that hides them.
    assert len(copy.splitlines()) == lines + 2 and '#line 1 ' in copy
    # Other builds have none.
    assert build('--generate-only').returncode == 0
    assert 'Breakpoints' not in (project / '.tallow-csharp/generated/Tallow.Game/Tallow.Game.csproj').read_text()
print('breakpoints: PASS')
