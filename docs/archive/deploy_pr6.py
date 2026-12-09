"""Stage or install PR 6, preserving installed changes with a three-way merge."""
from pathlib import Path
import datetime
import hashlib
import json
import shutil
import subprocess
import sys

ROOT=Path(__file__).resolve().parents[1]
LIVE=Path(r'C:\Users\Leon\Documents\stock_\Ships\Script').resolve()
BACKUPS=Path(r'C:\Users\Leon\POS-kos-sync-backups').resolve()
def digest(data):return hashlib.sha256(data).hexdigest()
def norm(data):return data.decode('utf-8-sig').replace('\r','').encode('utf-8')

if len(sys.argv)>1 and sys.argv[1]=='--apply':
    backup=Path(sys.argv[2]).resolve()
    assert backup.is_relative_to(BACKUPS)
    manifest=json.loads((backup/'manifest.json').read_text(encoding='utf-8'))
    # Check every precondition before touching any archive file.
    for record in manifest['files']:
        dest=(LIVE/record['path']).resolve()
        assert dest.is_relative_to(LIVE)
        before=digest(dest.read_bytes()) if dest.exists() else None
        assert before==record['before_sha256'],f'Changed since staging: {dest}'
        staged=backup/'staged/Script'/record['path']
        assert digest(staged.read_bytes())==record['after_sha256']
    for record in manifest['files']:
        dest=LIVE/record['path'];dest.parent.mkdir(parents=True,exist_ok=True)
        shutil.copy2(backup/'staged/Script'/record['path'],dest)
    for record in manifest['files']:
        assert digest((LIVE/record['path']).read_bytes())==record['after_sha256']
    manifest['installed']=True
    manifest['installed_at']=datetime.datetime.now().isoformat()
    (backup/'manifest.json').write_text(json.dumps(manifest,indent=2)+'\n',encoding='utf-8')
    print(json.dumps({'installed_files':len(manifest['files']),'backup':str(backup),'destination':str(LIVE)}))
    sys.exit()

head=subprocess.check_output(['git','rev-parse','HEAD'],cwd=ROOT,text=True).strip()
assert head=='bf264ecfae4f303e55ae26c9307312f307a02986',head
backup=BACKUPS/('pr-6-entry-handoff-'+datetime.datetime.now().strftime('%Y%m%d-%H%M%S'))
backup.mkdir(parents=True)
paths=subprocess.check_output(['git','diff-tree','--no-commit-id','--name-only','-r',head],cwd=ROOT,text=True).splitlines()
manifest={'head':head,'destination':str(LIVE),'installed':False,'files':[]}
for name in paths:
    if not name.startswith('Script/'):continue
    rel=name[7:]
    dest=(LIVE/rel).resolve();assert dest.is_relative_to(LIVE)
    desired=(ROOT/name).read_bytes()
    before=dest.read_bytes() if dest.exists() else None
    merged=desired;method='new'
    if before is not None:
        original=backup/'originals'/rel;original.parent.mkdir(parents=True,exist_ok=True)
        shutil.copy2(dest,original)
        base_result=subprocess.run(['git','show','HEAD^:'+name],cwd=ROOT,capture_output=True)
        if name.endswith('.ks') and base_result.returncode==0:
            inputs=backup/'merge_inputs'/rel;inputs.mkdir(parents=True)
            for label,content in [('live',before),('base',base_result.stdout),('desired',desired)]:
                (inputs/label).write_bytes(norm(content))
            result=subprocess.run(['git','merge-file','-p','--',str(inputs/'live'),str(inputs/'base'),str(inputs/'desired')],capture_output=True)
            assert result.returncode==0,f'Merge conflict, archive unchanged: {rel}\n{result.stderr.decode()}'
            merged=result.stdout
            if b'\r\n' in before:merged=merged.replace(b'\n',b'\r\n')
            method='three_way_preserve_live' if norm(before)!=norm(base_result.stdout) else 'update'
        else:
            assert before==desired,f'New asset already differs in game archive: {rel}'
            method='already_current'
    staged=backup/'staged/Script'/rel;staged.parent.mkdir(parents=True,exist_ok=True)
    staged.write_bytes(merged)
    manifest['files'].append({'path':rel,'method':method,'before_sha256':digest(before) if before is not None else None,'after_sha256':digest(merged)})

# Include unchanged libraries needed by the standalone compiler gate; these
# are validation inputs only and are never copied back into the game archive.
for rel in ['Libraries/lib_aerosim.ks','Libraries/Poseidon_SSTO/craft_Poseidon_SSTO.ks']:
    target=backup/'staged/Script'/rel;target.parent.mkdir(parents=True,exist_ok=True)
    shutil.copy2(LIVE/rel,target)
(backup/'manifest.json').write_text(json.dumps(manifest,indent=2)+'\n',encoding='utf-8')
print(json.dumps({'staged_files':len(manifest['files']),'backup':str(backup),
    'preserved_live_changes':[r['path'] for r in manifest['files'] if r['method']=='three_way_preserve_live']}))
