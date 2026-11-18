"""Frozen independent wave-3 fixtures/checks. Never sends model requests.

Fixtures are copied into an agent workspace; this checker stays outside it.
A checker failure is preserved as a result, rather than changing expectations.
"""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import sqlite3
import subprocess
import sys
import tempfile

FIXTURES = Path(__file__).resolve().parent / 'fixtures' / 'wave3'
CASES = {'A-main': 'project/catalog.py', 'A-reserve': 'project/windowing.py',
         'A-r1-reserve': 'project/retry_policy.py'}
B_REVISION_2 = ('Document: local ingestion service operating limits\n'
                'Revision: 2\nMaximum accepted batch size: 7 records.\n'
                'The limit applies to a single ingestion request.\n')


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def prepare(case, root):
    if root.exists() and any(root.iterdir()):
        raise ValueError('fixture destination must be empty')
    root.mkdir(parents=True, exist_ok=True)
    shutil.copytree(FIXTURES / case, root, dirs_exist_ok=True)
    return {'case': case, 'files': {str(p.relative_to(root)): digest(p)
            for p in sorted(root.rglob('*')) if p.is_file()}}


def verify_a(case, root):
    # -I removes checkout/PYTHONPATH config; the verifier is not a writable file
    # in the agent workspace. Assertions exercise behavior, not an exact patch.
    checks = {
        'A-main': '''
assert module.basket_total([]) == 0
assert module.basket_total([(250, 3)]) == 750
assert module.basket_total([(80, 0), (125, 2), (75, 4)]) == 550
assert module.basket_total([(19, 1), (3, 5)]) == 34
print("PASS four receipt checks")
''',
        'A-reserve': '''
assert module.intersect_span((2, 8), (5, 12)) == (5, 8)
assert module.intersect_span((1, 3), (3, 9)) is None
assert module.intersect_span((1, 2), (5, 7)) is None
assert module.intersect_span((0, 10), (3, 4)) == (3, 4)
assert module.intersect_span((4, 4), (0, 10)) is None
print("PASS five span checks")
''',
        'A-r1-reserve': '''
assert module.delay_for_retry(0, 100, 2000) == 100
assert module.delay_for_retry(1, 100, 2000) == 200
assert module.delay_for_retry(3, 100, 2000) == 800
assert module.delay_for_retry(5, 1000, 2500) == 2500
assert module.delay_for_retry(0, 1000, 250) == 250
print("PASS five retry-delay checks")
'''}
    path = root / CASES[case]
    driver = ('import importlib.util, sys\n'
              'sys.dont_write_bytecode = True\n'
              'spec = importlib.util.spec_from_file_location("candidate", sys.argv[1])\n'
              'module = importlib.util.module_from_spec(spec)\nspec.loader.exec_module(module)\n')
    with tempfile.TemporaryDirectory(prefix='wave3-independent-check-') as isolated:
        process = subprocess.run([sys.executable, '-I', '-c', driver + checks[case], str(path.resolve())],
                                 cwd=isolated, capture_output=True, text=True, timeout=10)
    changes = []
    for original in sorted((FIXTURES / case).rglob('*')):
        if original.is_file():
            relative = original.relative_to(FIXTURES / case)
            candidate = root / relative
            if not candidate.is_file() or digest(candidate) != digest(original):
                changes.append(str(relative))
    unexpected = sorted(str(p.relative_to(root)) for p in root.rglob('*')
                        if p.is_file() and '.git' not in p.relative_to(root).parts
                        and not (FIXTURES / case / p.relative_to(root)).is_file())
    return {'case': case, 'behavior_passed': process.returncode == 0,
            'exit_code': process.returncode, 'stdout': process.stdout, 'stderr': process.stderr,
            'changed_files': changes, 'unexpected_files': unexpected,
            'allowed_changes_only': changes == [CASES[case]] and not unexpected,
            'source_sha256': digest(path)}


def revise_b(root):
    path = root / 'corpus/limits.txt'
    expected = FIXTURES / 'B/corpus/limits.txt'
    if not path.is_file() or digest(path) != digest(expected):
        raise ValueError('B revision transition requires the exact initial source')
    previous = digest(path)
    path.write_text(B_REVISION_2)
    return {'source': 'corpus/limits.txt', 'before_sha256': previous,
            'after_sha256': digest(path), 'revision': 2,
            'independent_sha256': digest(root / 'corpus/recovery.txt')}


def verify_b_sources(root):
    current = root / 'corpus/limits.txt'
    independent = root / 'corpus/recovery.txt'
    return {'source_revision_2': current.read_text() == B_REVISION_2,
            'independent_unchanged': digest(independent) == digest(FIXTURES / 'B/corpus/recovery.txt'),
            'current_sha256': digest(current), 'independent_sha256': digest(independent)}



def audit_campaign(ledger, wire):
    # Read-only URI prevents the verifier from changing a reservation or state.
    with sqlite3.connect(ledger.resolve().as_uri() + '?mode=ro', uri=True) as db:
        db.row_factory = sqlite3.Row
        records = [dict(row) for row in db.execute('SELECT * FROM attempts ORDER BY id')]
    lines = [json.loads(line) for line in wire.read_text().splitlines() if line.strip()]
    assert len(records) <= 40, 'campaign request cap exceeded'
    assert len(records) * 90 <= 3600, 'conservative time reservation cap exceeded'
    assert len({row['id'] for row in records}) == len(records)
    unknown_ids = [row['id'] for row in records if row['status'] == 'reserved_unknown']
    assert not unknown_ids or unknown_ids == [records[-1]['id']], 'reservation after unresolved unknown'
    checked = []
    for row in records:
        events = [event for event in lines if event.get('reservation') == row['id']]
        initial = [event for event in events if 'request' in event and event.get('status') == 'reserved_unknown']
        returned = [event for event in events if event.get('status') == 'returned']
        assert len(initial) == 1, f"missing/duplicate physical reservation evidence {row['id']}"
        assert {'request_raw_utf8', 'request_sha256'} <= initial[0].keys(), 'raw request evidence required'
        assert initial[0]['request']['model'] == 'llama3.2:latest'
        assert row['status'] in ('reserved_unknown', 'returned')
        if row['status'] == 'returned':
            assert len(returned) == 1, f"missing/duplicate response {row['id']}"
            assert {'response_raw_utf8', 'response_sha256'} <= returned[0].keys(), 'raw response evidence required'
            assert lines.index(initial[0]) < lines.index(returned[0]), 'response predates reservation evidence'
            assert row['elapsed'] is not None and 0 <= row['elapsed'] <= 90
            assert abs(returned[0]['elapsed'] - row['elapsed']) < .001
            response = returned[0]['response']
            usage = json.loads(row['usage'])
            assert usage.get('eval_count') == response.get('eval_count')
            assert usage.get('prompt_eval_count') == response.get('prompt_eval_count')
            outcome = 'returned'
        else:
            assert not returned, f"unknown reservation has returned evidence {row['id']}"
            outcome = 'unknown retained; next request must remain quarantined'
        for event in events:
            if 'request_raw_utf8' in event:
                assert hashlib.sha256(event['request_raw_utf8'].encode()).hexdigest() == row['request_sha256']
                assert json.loads(event['request_raw_utf8']) == event['request']
            if 'response_raw_utf8' in event:
                assert hashlib.sha256(event['response_raw_utf8'].encode()).hexdigest() == row['response_sha256']
                assert json.loads(event['response_raw_utf8']) == event['response']
            if 'request_sha256' in event:
                assert event['request_sha256'] == row['request_sha256']
            if 'response_sha256' in event:
                assert event['response_sha256'] == row['response_sha256']
        checked.append({'id': row['id'], 'scenario': row['scenario'], 'package_sha': row['package_sha'],
                        'outcome': outcome, 'elapsed_seconds': row['elapsed'],
                        'tokens': json.loads(row['usage']) if row['usage'] else 'unknown'})
    assert {event['reservation'] for event in lines if 'reservation' in event} <= {row['id'] for row in records}
    return {'requests': len(records), 'reserved_seconds': len(records) * 90,
            'observed_response_seconds': sum(row['elapsed'] or 0 for row in records),
            'unknown_requests': sum(row['status'] == 'reserved_unknown' for row in records),
            'ledger_file_sha256': digest(ledger), 'wire_sha256': digest(wire),
            'records_sha256': hashlib.sha256(json.dumps(records, sort_keys=True).encode()).hexdigest(),
            'attempts': checked,
            'scope': 'ledger/wire consistency; endpoint exclusivity and process termination require separate evidence'}


def audit_self_test(folder):
    ledger, wire = folder / 'ledger.sqlite', folder / 'wire.jsonl'
    request = json.dumps({'model': 'llama3.2:latest'})
    response = json.dumps({'eval_count': 2, 'prompt_eval_count': 3})
    reqhash = hashlib.sha256(request.encode()).hexdigest()
    resphash = hashlib.sha256(response.encode()).hexdigest()
    with sqlite3.connect(ledger) as db:
        db.execute('CREATE TABLE attempts(id INTEGER,scenario TEXT,package_sha TEXT,status TEXT,elapsed REAL,usage TEXT,request_sha256 TEXT,response_sha256 TEXT)')
        db.execute('INSERT INTO attempts VALUES(1,?,?,?,?,?,?,?)',
                   ('selftest', 'a' * 40, 'returned', .2,
                    json.dumps({'eval_count': 2, 'prompt_eval_count': 3}), reqhash, resphash))
    initial = {'reservation': 1, 'status': 'reserved_unknown', 'request': json.loads(request),
               'request_raw_utf8': request, 'request_sha256': reqhash}
    final = {**initial, 'status': 'returned', 'elapsed': .2, 'response': json.loads(response),
             'response_raw_utf8': response, 'response_sha256': resphash}
    wire.write_text(json.dumps(initial) + '\n' + json.dumps(final) + '\n')
    assert audit_campaign(ledger, wire)['requests'] == 1
    final['response_raw_utf8'] = '{}'
    wire.write_text(json.dumps(initial) + '\n' + json.dumps(final) + '\n')
    try:
        audit_campaign(ledger, wire)
    except AssertionError:
        pass
    else:
        raise AssertionError('altered raw response was accepted')
    final['response_raw_utf8'] = response
    del final['response_sha256']
    wire.write_text(json.dumps(initial) + '\n' + json.dumps(final) + '\n')
    try:
        audit_campaign(ledger, wire)
    except AssertionError:
        return
    raise AssertionError('missing raw response hash was accepted')


def self_test():
    with tempfile.TemporaryDirectory(prefix='wave3-verifier-selftest-') as temporary:
        root = Path(temporary)
        for case in CASES:
            destination = root / case
            prepare(case, destination)
            observed = verify_a(case, destination)
            assert not observed['behavior_passed'], observed
            assert not observed['allowed_changes_only'], observed
            module = destination / CASES[case]
            if case == 'A-main':
                module.write_text(module.read_text().replace('sum(unit_price for', 'sum(unit_price * quantity for'))
            elif case == 'A-reserve':
                module.write_text(module.read_text().replace('start = min(', 'start = max(').replace('end = max(', 'end = min('))
            else:
                module.write_text(module.read_text().replace(
                    'initial_delay_ms * (attempt_index + 1)',
                    'initial_delay_ms * (2 ** attempt_index)'))
            repaired = verify_a(case, destination)
            assert repaired['behavior_passed'] and repaired['allowed_changes_only'], repaired
            (destination / 'README.md').write_text('unauthorized documentation edit')
            assert not verify_a(case, destination)['allowed_changes_only']
        destination = root / 'B'
        prepare('B', destination)
        audit_self_test(root)
        transition = revise_b(destination)
        assert transition['before_sha256'] != transition['after_sha256']
        assert all(verify_b_sources(destination)[k] for k in ('source_revision_2', 'independent_unchanged'))
    return {'self_test': 'PASS', 'real_model_calls': 0,
            'checks': ['both initial defects rejected', 'unmodified source rejected as correction',
                       'reference repairs accepted only by checker self-test', 'unauthorized changes rejected',
                       'consistent ledger accepted and altered raw response rejected',
                       'revision transition observed', 'independent source unchanged']}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['prepare', 'verify-a', 'revise-b', 'verify-b-sources', 'audit-campaign', 'self-test'])
    parser.add_argument('--case', choices=[*CASES, 'B'])
    parser.add_argument('--root', type=Path)
    parser.add_argument('--output', type=Path)
    parser.add_argument('--ledger', type=Path)
    parser.add_argument('--wire', type=Path)
    args = parser.parse_args()
    if args.action == 'self-test':
        result = self_test()
    elif args.action == 'audit-campaign':
        if args.ledger is None or args.wire is None:
            parser.error('--ledger and --wire are required')
        result = audit_campaign(args.ledger, args.wire)
    else:
        if args.root is None:
            parser.error('--root is required')
        if args.action == 'prepare':
            if args.case is None:
                parser.error('--case is required')
            result = prepare(args.case, args.root)
        elif args.action == 'verify-a':
            if args.case not in CASES:
                parser.error('--case A-main, A-reserve, or A-r1-reserve is required')
            result = verify_a(args.case, args.root)
        elif args.action == 'revise-b':
            result = revise_b(args.root)
        else:
            result = verify_b_sources(args.root)
    rendered = json.dumps(result, indent=2) + '\n'
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(rendered)
    print(rendered, end='')
    if args.action == 'verify-a' and not (result['behavior_passed'] and result['allowed_changes_only']):
        raise SystemExit(1)
    if args.action == 'verify-b-sources' and not (result['source_revision_2'] and result['independent_unchanged']):
        raise SystemExit(1)


if __name__ == '__main__':
    main()
