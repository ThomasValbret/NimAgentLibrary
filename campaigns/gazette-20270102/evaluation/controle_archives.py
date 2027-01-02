"""Vérification hors ligne des 32 archives et du texte réellement transmis."""
from pathlib import Path
import csv, hashlib, json, zipfile

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / 'echanges'

def sha(b):
    return hashlib.sha256(b).hexdigest()

def verify_archives():
    goal = (ROOT / 'mission.txt').read_text(encoding='utf-8').strip()
    idx = json.loads((OUT / 'index.json').read_text())
    assert len(idx) == len({row['id'] for row in idx}) == 32
    results = {}
    for folder in (ROOT, ROOT / 'diagnostic-g'):
        with (folder / 'qualifications.csv').open() as f:
            results.update((r['id'],r) for r in csv.DictReader(f))
    assert set(results) == {row['id'] for row in idx}
    exchanges = changes = images = apps = events = 0
    for row in idx:
        name = row['id']
        a = OUT / (name + '.zip')
        assert row['goal_sha256'] == sha(goal.encode())
        assert row['agent'] == results[name]['harnais']
        assert row['agent_sha256'] == sha((ROOT / 'agents' / (row['agent'] + '.nim')).read_bytes())
        assert row['sha256_archive'] == sha(a.read_bytes())
        assert row['sha256_lecture'] == sha((OUT / (name + '.txt')).read_bytes())
        with zipfile.ZipFile(a) as z:
            files = z.namelist()
            assert len(files) == len(set(files))
            assert all(not Path(n).is_absolute() and '..' not in Path(n).parts for n in files)
            assert z.testzip() is None
            initial = json.loads(z.read('initial.json'))
            assert len(initial) == 328
            for path,h in initial.items():
                assert sha(z.read('rendu/'+path)) == h
            apps += int(any(n.endswith('/serveur.py') for n in files))
            images += sum(n.endswith('.png') for n in files)
            manip = {e['fichier']:e for e in json.loads(z.read('transformations.json'))}
            ledger = json.loads(z.read('registre.json'))
            proof = json.loads(((ROOT / 'diagnostic-g' if name[0]=='G' else ROOT) / 'preuves' / (name+'.json')).read_bytes())
            assert row['evenements'] == len(z.read('journal.jsonl').splitlines()) == len(proof['evenements'])
            events += row['evenements']
            for filename,checksum in proof['empreintes'].items():
                if filename in manip:
                    assert checksum == manip[filename]['sha256_original']
                    checksum = manip[filename]['sha256_export']
                assert sha(z.read(filename)) == checksum, (name, filename)
            assert len(ledger) == row['appels'] == int(results[name]['appels_ok'])
            for call in ledger:
                n = f"{call['n']:04d}"
                assert sha(z.read(n+'.request')) == call['q']
                response = json.loads(z.read(n+'.response'))
                assert all('encrypted_content' not in item for item in response.get('output',[]))
                json.loads(z.read(n+'.reply'))
                if n == '0001':
                    for ext in ('.sdk','.request'):
                        req = json.loads(z.read(n+ext))
                        msgs = req.get('messages',req.get('input'))
                        assert [m['role'] for m in msgs if goal in m.get('content','')] == ['user']
                exchanges += 1
            changes += sum(e['blocs_opaques_retires'] for e in manip.values())
    assert (exchanges,changes,images,apps,events) == (536,163,294,19,5786)
    with zipfile.ZipFile(OUT/'repetitions.zip') as z:
        assert z.testzip() is None
        assert len({n.split('/')[0] for n in z.namelist() if n.startswith('sim-')})==28
    print('32 archives, 536 échanges, 5 786 événements, 19 applications et 294 captures contrôlés.')

if __name__ == '__main__':
    if not __debug__:
        raise RuntimeError("Les assertions Python doivent être actives")
    verify_archives()
