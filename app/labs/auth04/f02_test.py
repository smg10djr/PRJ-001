"""F01 / F02 (docs/40-tasks/PRJ-001-AUTH-04-F-tests.md). Run from the repository root:
    python3 -I app/labs/auth04/f02_test.py
F01: the real DDL passes check.py (T01~T25), no trigger, no FK violation.
F02: copies of the DDL folder without the approval column, without the composite FK, or with the FK columns in
the wrong order must make check.py FAIL. Nothing is patched in: the copies live in a temp folder and the real
files are never written."""
import os, re, shutil, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
REAL = os.path.normpath(os.path.join(HERE, '..', '..', 'prj001', 'db'))
CHECK = os.path.join(HERE, 'check.py')
FK = re.compile(r'  FOREIGN KEY \(approved_grant_id,approved_by,warehouse_id,owner_id\)\n    REFERENCES scope_grant\([^\n]*\),\n')
COL = '  approved_grant_id INTEGER,\n'
CHK = '  CHECK (approved_grant_id IS NULL OR approved_by IS NOT NULL),\n'
results = []

def run(db_dir):
    env = dict(os.environ, AUTH04_DB_DIR=db_dir)
    p = subprocess.run([sys.executable, '-I', CHECK], env=env, capture_output=True, text=True, encoding='utf-8')
    return p.returncode, p.stdout + p.stderr

def variant(edit):
    tmp = tempfile.mkdtemp(prefix='auth04_f02_')
    try:
        shutil.copytree(REAL, tmp, dirs_exist_ok=True)
        path = os.path.join(tmp, '15_count_evidence.sql')
        text = open(path, encoding='utf-8').read()
        new = edit(text)
        assert new != text, 'edit did not change the copy'
        open(path, 'w', encoding='utf-8').write(new)
        return run(tmp)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

def check(name, ok, detail=''):
    results.append(ok)
    print(('PASS ' if ok else 'FAIL ') + name + ('' if ok else '  ' + detail))

before = {f: open(os.path.join(REAL, f), 'rb').read() for f in os.listdir(REAL) if f.endswith('.sql')}
code, out = run(REAL)
check('F01 real DDL: check.py passes T01~T25 (no trigger, FK clean)', code == 0 and '25/25 passed' in out, out[-300:])

code, out = variant(lambda t: FK.sub('', t.replace(COL, '').replace(CHK, '')))
check('F02a column and FK missing -> check fails', code != 0 and 'FAIL' in out, f'exit={code}')
code, out = variant(lambda t: FK.sub('', t))
check('F02b composite FK missing -> check fails', code != 0 and 'FAIL T25' in out and 'stopping before the data checks' in out, f'exit={code}')
code, out = variant(lambda t: t.replace('FOREIGN KEY (approved_grant_id,approved_by,warehouse_id,owner_id)',
                                        'FOREIGN KEY (approved_grant_id,warehouse_id,approved_by,owner_id)'))
check('F02c FK columns in the wrong order -> check fails (FAIL line or SQLite foreign key mismatch)', code != 0 and ('FAIL' in out or 'foreign key mismatch' in out), f'exit={code} {out[-200:]}')
after = {f: open(os.path.join(REAL, f), 'rb').read() for f in before}
check('F02d real DDL files untouched, nothing auto-filled', before == after)
print(f'F01/F02: {sum(results)}/{len(results)} passed')
sys.exit(0 if all(results) else 1)
