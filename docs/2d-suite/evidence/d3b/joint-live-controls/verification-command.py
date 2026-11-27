from pathlib import Path
import hashlib, re, subprocess
root=Path.cwd(); ev=root/'docs/2d-suite/evidence/d3b/joint-live-controls'; count=0
def check(ok, label):
    global count
    assert ok, label
    count+=1; print('PASS',label)
def git(*args): return subprocess.check_output(['git',*args],cwd=root)
check(git('branch','--show-current').decode().strip()=='feature/2d-suite','suite branch')
check(git('rev-parse','HEAD').decode().strip()=='114fc61c9df38c5cb1aac60688d192a0336b652b','resumed checkpoint')
subprocess.run(['git','merge-base','--is-ancestor','5ff2f02326d7a7eefa2e4d76b2f9fffceb408896','HEAD'],check=True)
check(True,'reviewed-pin ancestry')
check(str(root).encode() in git('worktree','list','--porcelain'),'registered suite worktree')
for name in git('ls-files','tests/fixtures/2d-suite-baseline').decode().splitlines():
    check((root/name).read_bytes()==git('show','HEAD:'+name),'baseline bytes '+name)
for kind in ('scene-test','packed-scene-test'):
    text=(ev/(kind+'.txt')).read_text(); old=(ev.parent/'body-geometry'/(kind+'.txt')).read_text()
    gates=set(re.findall(r'^(?:D3[ab].*RESULT PASS.*|D3b .* SKIP.*)$',old,re.M))
    check(len(gates)>25,kind+' previous gate inventory')
    for gate in sorted(gates): check(gate in text,kind+' '+gate)
    check('D3b joint-live-controls RESULT PASS' in text,kind+' live controls')
    check('FAIL:' not in text and 'RESULT FAIL' not in text,kind+' no failing gates')
for kind in ('baseline-headless','packed-baseline'):
    text=(ev/(kind+'.txt')).read_text()
    for token in ('D1 RESULT PASS y=0.4800 contact=True enter=True exit=True ray=True hierarchy=True starts=1','D1 DESTROY'):
        check(token in text,kind+' '+token)
check('D3b joint-live-controls RESULT FAIL' in (ev/'scene-regression.txt').read_text(),'regression reproduced')
for kind in ('build-regression-fixed','engine-build-final','engine-build-expanded'):
    text=(ev/(kind+'.txt')).read_text()
    check('Done. Launcher:' in text,kind+' complete')
    check('Generated 731 native/C# bindings (ABI 7d53a43cda9c2060).' in text,kind+' regenerated ABI')
check('ERROR' not in (ev/'player-build.txt').read_text(),'Player build no errors')
check('Build succeeded.' in (ev/'exporter-build.txt').read_text(),'exporter build')
check('Linux player packaged at ' in (ev/'export-packed.txt').read_text(),'packed export')
source=subprocess.check_output(['git','-C','/home/zerker24/GitWorktrees/tallow-dev','diff','--binary'])
check(hashlib.sha256(source).hexdigest()=='6c80f126a3e49873efa86baa129fd48ca71375e5f552e584e0ecebe045c4af5d','source tracked diff preserved')
check(not git('diff','--name-only','--','native','Managed','tests').strip(),'native/generated tracked API/baseline unchanged')
roadmap=Path('/home/zerker24/Desktop/Tallow 2D Suite Progress.md').read_bytes()
before=Path('/tmp/tallow-d3b-joint-live-roadmap-before.md').read_bytes()
check(roadmap.startswith(before),'roadmap append only')
check(re.findall(rb'^- \[[ x]\].*$',roadmap,re.M)==re.findall(rb'^- \[[ x]\].*$',before,re.M),'every checklist line identical')
check(b'\n- D3b blocked \xe2\x80\x94 ' in roadmap[len(before):],'required blocked prefix')
for path in (root/'docs/2d-suite/evidence/d3b/joint-live-controls.md',root/'ARCHITECTURE.md'):
    for link in re.findall(r'\]\(([^)]+)\)',path.read_text()):
        if '://' in link or link.startswith('#'): continue
        check((path.parent/link.split('#')[0]).exists(),path.name+' link '+link)
subprocess.run(['git','diff','--check'],check=True)
subprocess.run(['git','diff','--cached','--check'],check=True)
check(True,'working/staged whitespace')
print('VERIFICATION PASS',count,'checks')
