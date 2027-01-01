#!/usr/bin/env python3
"""Graph links follow their pins by name when an ECS data type's fields move, and drop when a field is removed."""
from pathlib import Path
import subprocess
import sys
import tempfile

LAUNCHER = Path(__file__).resolve().parent.parent / 'build/Debug_Linux64/TallowLauncher/TallowLauncher'
GRAPH = '''graph "Each" tick-input
node 1 event.update 0 0
node 2 ecs:Game.Stats.each 250 0 ""
node 3 debug.lognumber 550 0 "" "speed" "0"
link 1 0 2 0 "" ""
link 2 0 3 0 "Body" ""
link 2 3 3 2 "speed" "Value"
'''


def compiled(fields):
    with tempfile.TemporaryDirectory() as folder:
        project = Path(folder)
        (project / '.tallow-csharp').mkdir()
        (project / 'src').mkdir()
        (project / 'project.tallow').write_text('name = Test\n')
        rows = ['Game.Stats\t@layout\tcandidate'] + [f'Game.Stats\t{name}\tfloat' for name in fields]
        (project / '.tallow-csharp/ecs-data.tsv').write_text('\n'.join(rows) + '\n')
        (project / 'src/Each.tgraph').write_text(GRAPH)
        subprocess.run([LAUNCHER, '--graph-compile', project / 'src/Each.tgraph', 'Game'], check=True, timeout=60,
                       stdout=subprocess.DEVNULL)
        return (project / 'src/Each.cs').read_text()


if not LAUNCHER.exists():
    sys.exit(f'Build the launcher first: {LAUNCHER}')
for fields in (['health', 'speed'], ['health', 'armour', 'speed'], ['speed', 'health']):
    code = compiled(fields)
    assert 'ecsData2.speed' in code and 'ecsData2.health' not in code and 'ecsData2.armour' not in code, (fields, code)
code = compiled(['health', 'armour'])
assert 'ecsData2.' not in code, code
print('graph links: PASS')
