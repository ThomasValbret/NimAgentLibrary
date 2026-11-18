"""Frozen independent wave-3 fixtures/checks. Never sends model requests.

Fixtures are copied into an agent workspace; this checker stays outside it.
A checker failure is preserved as a result, rather than changing expectations.
"""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

FIXTURES = Path(__file__).resolve().parent / 'fixtures' / 'wave3'
CASES = {'A-main': 'project/catalog.py', 'A-reserve': 'project/windowing.py'}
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
            else:
                module.write_text(module.read_text().replace('start = min(', 'start = max(').replace('end = max(', 'end = min('))
            repaired = verify_a(case, destination)
            assert repaired['behavior_passed'] and repaired['allowed_changes_only'], repaired
            (destination / 'README.md').write_text('unauthorized documentation edit')
            assert not verify_a(case, destination)['allowed_changes_only']
        destination = root / 'B'
        prepare('B', destination)
        transition = revise_b(destination)
        assert transition['before_sha256'] != transition['after_sha256']
        assert all(verify_b_sources(destination)[k] for k in ('source_revision_2', 'independent_unchanged'))
    return {'self_test': 'PASS', 'real_model_calls': 0,
            'checks': ['both initial defects rejected', 'unmodified source rejected as correction',
                       'reference repairs accepted only by checker self-test', 'unauthorized changes rejected',
                       'revision transition observed', 'independent source unchanged']}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['prepare', 'verify-a', 'revise-b', 'verify-b-sources', 'self-test'])
    parser.add_argument('--case', choices=[*CASES, 'B'])
    parser.add_argument('--root', type=Path)
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    if args.action == 'self-test':
        result = self_test()
    else:
        if args.root is None:
            parser.error('--root is required')
        if args.action == 'prepare':
            if args.case is None:
                parser.error('--case is required')
            result = prepare(args.case, args.root)
        elif args.action == 'verify-a':
            if args.case not in CASES:
                parser.error('--case A-main or A-reserve is required')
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
