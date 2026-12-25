"""Installed wave-3 examples: deterministic providers, real files/processes, no model calls.

The same public example sources are compiled in a clean external directory. Their
fixture branch is explicit; unmodified real-provider branches are compiled only.
"""
import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tarfile
import tempfile
import time

from consumer_isolation import assert_memory_isolated, assert_work_isolated, assert_delegation_isolated

ROOT = Path(__file__).resolve().parents[1]


def run(args, cwd, env, timeout=240):
    start = time.monotonic()
    p = subprocess.run(list(map(str, args)), cwd=cwd, env=env, text=True,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout)
    assert p.returncode == 0, f'{args} failed ({p.returncode}):\n{p.stdout}'
    return p.stdout, round(time.monotonic() - start, 3)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source-repo', type=Path, default=ROOT)
    parser.add_argument('--revision', default='HEAD')
    parser.add_argument('--report', type=Path, default=ROOT / 'build/U/wave3-evidence.json')
    args = parser.parse_args()
    source = args.source_repo.resolve()
    env = os.environ.copy()
    for key in list(env):
        if key.endswith('API_KEY') or key.startswith(('NIMAGENT_COSTS_', 'OLLAMA_')):
            env.pop(key)
    revision, _ = run(['git', 'rev-parse', args.revision], source, env)
    revision = revision.strip()
    version, _ = run(['nim', '--version'], source, env)
    proof = {'revision': revision, 'nim_version': version.splitlines()[0],
             'real_model_calls': 0, 'decision_source': 'explicit deterministic fixture',
             'toolchain_and_model_preparation': 'preexisting Nim/GCC/Python; no model used or prepared',
             'checks': []}
    with tempfile.TemporaryDirectory(prefix='nimagent-wave3-consumer-') as temporary:
        temp = Path(temporary).resolve()
        assert not temp.is_relative_to(source), 'TMPDIR must be outside checkout'
        unpacked = temp / 'install-source'
        unpacked.mkdir()
        archive = subprocess.check_output(['git', 'archive', '--format=tar', revision], cwd=source)
        with tarfile.open(fileobj=io.BytesIO(archive)) as stream:
            stream.extractall(unpacked, filter='data')
        nimble = temp / 'packages'
        nimble.mkdir()
        (nimble / 'packages_official.json').write_text('[]\n')
        _, proof['package_install_seconds'] = run(['nimble', '--offline', '--useSystemNim', f'--nimbleDir:{nimble}', '-y', 'install'], unpacked, env)
        installed = next((nimble / 'pkgs2').glob('nimagent-*/nimagent.nim')).parent
        unpacked.rename(temp / 'retired-source')
        retired = temp / 'retired-source'
        proof['installed_source_moved'] = True
        started = time.monotonic()
        consumer = temp / 'consumer'
        shutil.copytree(retired / 'tests/consumers/wave3', consumer)
        for name in ['repair', 'revision']:
            shutil.copy2(retired / f'examples/example_usage_{name}.nim', consumer / f'{name}.nim')
        shutil.copy2(retired / 'examples/repair_stop_report.nim', consumer / 'repair_stop_report.nim')
        shutil.copy2(retired / 'examples/capture_scrub.nim', consumer / 'capture_scrub.nim')
        proof['example_configuration_seconds'] = round(time.monotonic() - started, 3)
        for profile, flags in [('offline', ['-d:nimagentProfile=offline', '-u:ssl']),
                               ('standard', ['-d:ssl'])]:
            for name in ['quickstart', 'repair', 'revision']:
                program = consumer / f'{name}.nim'
                imports = sorted(set(re.findall(r'\bnimagent(?:/[A-Za-z0-9_/]+)?', '\n'.join(
                    line for line in program.read_text().splitlines() if line.startswith('import ')))))
                allowed = {'nimagent', 'nimagent/tools/work_tools', 'nimagent/memory', 'nimagent/mcp', 'nimagent/delegation'}
                assert set(imports) <= allowed, imports
                binary = consumer / f'{profile}-{name}'
                log, compiled = run(['nim', 'c', '--processing:filenames', '--listFullPaths:on', *flags,
                    '-d:usageFixture', f'--nimblePath:{nimble / "pkgs2"}',
                    f'--nimcache:{temp / (profile + "-" + name)}', f'-o:{binary}', program.name], consumer, env)
                modules = sorted(set(re.findall(r'import: (.+\.nim) \[Processing\]', log)))
                sdk = sorted(str(Path(item).relative_to(installed)) for item in modules if str(installed) in item)
                assert all(item + '.nim' in sdk for item in imports), (imports, sdk)
                assert not any('/lab/' in item or '/deep/' in item or 'sql_store.nim' in item or
                    'codezero/agent_app.nim' in item for item in sdk), sdk
                if name != 'revision':
                    assert_memory_isolated(profile, sdk, binary)
                    assert 'nimagent/mcp.nim' not in sdk
                    assert_delegation_isolated(profile, sdk, binary)
                if name == 'quickstart':
                    assert_work_isolated(profile, sdk, binary)
                if profile == 'offline':
                    assert not any('httpclient' in item or 'openssl' in item for item in modules)
                    assert 'nimagent/memory/vector_memory.nim' not in sdk
                start = time.monotonic()
                details = {}
                if name == 'quickstart':
                    output, _ = run([binary], consumer, env)
                    assert 'PASS quickstart: 42' in output
                elif name == 'repair':
                    repo = temp / f'{profile}-disposable-repo'
                    repo.mkdir()
                    (repo / 'calc.py').write_text('def total(a, b):\n    return a - b\n')
                    for git_args in [['init', '-q'], ['config', 'user.name', 'usage fixture'],
                                     ['config', 'user.email', 'fixture@example.invalid'], ['add', '.'],
                                     ['commit', '-qm', 'fixture']]:
                        run(['git', *git_args], repo, env)
                    verifier = temp / f'{profile}-verify.py'
                    verifier.write_text('import runpy\nf = runpy.run_path("calc.py")["total"]\n'
                                        'assert f(5, 2) == 7\nassert f(-2, 8) == 6\nprint("VERIFIED sums")\n')
                    before = hashlib.sha256(verifier.read_bytes()).hexdigest()
                    output, _ = run([binary, repo, 'calc.py', verifier, 'The total function returns incorrect sums. Fix and verify it.'], consumer, env)
                    assert (repo / 'calc.py').read_text() == 'def total(a, b):\n    return a + b\n'
                    verified, _ = run(['python3', verifier], repo, env)
                    assert 'VERIFIED sums' in verified
                    assert hashlib.sha256(verifier.read_bytes()).hexdigest() == before
                    diff, _ = run(['git', 'diff', '--', 'calc.py'], repo, env)
                    assert '+    return a + b' in diff and '-    return a - b' in diff
                    assert 'verify passed: VERIFIED sums' in output
                    details = {'diff': diff, 'outside_verifier_unchanged': True}
                else:
                    run(['nim', 'c', *flags, f'--nimblePath:{nimble / "pkgs2"}',
                         f'--nimcache:{temp / (profile + "-inspect")}',
                         f'-o:{consumer / (profile + "-inspect")}', 'inspect.nim'], consumer, env)
                    state = temp / f'{profile}-knowledge'
                    authority = temp / f'{profile}-authority.txt'
                    authority.write_text('retention_days = 30\n')
                    first, _ = run([binary, 'observe', state, authority, consumer / 'source_server.py'], consumer, env)
                    assert 'Retention is 30 days [authority].' in first
                    authority.write_text('retention_days = 7\n')
                    second, _ = run([binary, 'verify', state, authority, consumer / 'source_server.py'], consumer, env)
                    assert 'Retention is 7 days [authority]' in second and 'parent=verify' in second
                    for phase in [first, second]:
                        assert 'Tools after read: 1' in phase and 'Tools after conclusion: 1' in phase, phase
                    original_revision = re.search(r'revision=([a-f0-9]{64})', first).group(1)
                    inspected, _ = run([consumer / f'{profile}-inspect', state, original_revision], consumer, env)
                    assert 'PASS persisted finding' in inspected
                    output = first + second + inspected
                    details = {'processes': 2, 'source_changed_by_host': True,
                               'first_observed_finding': '30 days', 'corrected_observed_finding': '7 days'}
                elapsed = round(time.monotonic() - start, 3)
                linked, _ = run(['ldd', binary], consumer, env)
                if profile == 'offline':
                    assert 'libssl' not in linked and 'libsqlite' not in linked, linked
                proof['checks'].append({'name': name, 'profile': profile, 'imports': imports,
                    'sdk_modules': sdk, 'sdk_module_count': len(sdk), 'total_module_count': len(modules),
                    'compile_seconds': compiled, 'first_useful_execution_seconds': elapsed,
                    'output': output.strip(), 'binary_bytes': binary.stat().st_size,
                    'example_sha256': hashlib.sha256(program.read_bytes()).hexdigest(), **details})
                print(f'PASS {profile}/{name}: imports={len(imports)}, SDK modules={len(sdk)}, run={elapsed}s', flush=True)
        # Real full-journey branches compile against an OpenAI-capable profile only.
        # They require explicit API env at runtime and send no inference here.
        for name in ['repair', 'revision']:
            shutil.copy2(retired / 'examples/journey_api_provider.nim', consumer / 'journey_api_provider.nim')
        shutil.copy2(retired / 'examples/repair_stop_report.nim', consumer / 'repair_stop_report.nim')
        shutil.copy2(retired / 'examples/capture_scrub.nim', consumer / 'capture_scrub.nim')
        proof['real_provider_compile_only'] = []
        for name in ['repair', 'revision']:
            _, elapsed = run(['nim', 'c', '-d:ssl', '-d:nimagentProfile=openai',
                f'--nimblePath:{nimble / "pkgs2"}', f'--nimcache:{temp / ("openai-" + name)}',
                f'-o:{consumer / ("openai-" + name)}', f'{name}.nim'], consumer, env)
            proof['real_provider_compile_only'].append({
                'name': name, 'profile': 'openai', 'seconds': elapsed, 'executed': False,
                'note': 'full journey requires NIMAGENT_CAMPAIGN_PROVIDER=openai|api at runtime'})
    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(json.dumps(proof, indent=2) + '\n')
    print('PASS installed wave3 examples:', args.report)


if __name__ == '__main__':
    main()
