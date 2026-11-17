"""Installed external wave-2 acceptance; local fixtures only, no paid model calls.

All SDK sources, consumers and author contracts are taken from one frozen Git
revision, installed with isolated Nimble, and tested after installation-source move.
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

ROOT = Path(__file__).resolve().parents[1]


def run(args, cwd, env):
    started = time.monotonic()
    process = subprocess.run(list(map(str, args)), cwd=cwd, env=env, text=True,
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=240)
    assert process.returncode == 0, f"command {args} failed ({process.returncode}):\n{process.stdout}"
    return process.stdout, round(time.monotonic() - started, 3)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source-repo', type=Path, default=ROOT)
    parser.add_argument('--revision', default='HEAD')
    parser.add_argument('--report', type=Path, default=ROOT / 'build/Q/wave2-evidence.json')
    parser.add_argument('--only', choices=['quickstart', 'runtime', 'memory-only', 'memory', 'memory-author', 'mcp', 'delegation', 'composed'])
    args = parser.parse_args()
    source_repo = args.source_repo.resolve()
    env = os.environ.copy()
    for key in list(env):
        if key.endswith('API_KEY') or key.startswith('NIMAGENT_COSTS_'):
            env.pop(key)
    revision, _ = run(['git', 'rev-parse', args.revision], source_repo, env)
    revision = revision.strip()
    version, _ = run(['nim', '--version'], source_repo, env)
    proof = {'revision': revision, 'nim_version': version.splitlines()[0],
             'installed_source_moved': False, 'real_model_calls': 0,
             'scope': 'deterministic consumer decisions with real local storage/process effects', 'checks': []}
    with tempfile.TemporaryDirectory(prefix='nimagent-wave2-consumer-') as temporary:
        temporary = Path(temporary).resolve()
        assert not temporary.is_relative_to(source_repo), 'TMPDIR must be outside checkout'
        install_source = temporary / 'install-source'
        install_source.mkdir()
        archive = subprocess.check_output(['git', 'archive', '--format=tar', revision], cwd=source_repo)
        with tarfile.open(fileobj=io.BytesIO(archive)) as stream:
            stream.extractall(install_source, filter='data')
        nimble = temporary / 'packages'
        run(['nimble', f'--nimbleDir:{nimble}', '-y', 'install'], install_source, env)
        installed = next((nimble / 'pkgs2').glob('nimagent-*/nimagent.nim')).parent
        retired = temporary / 'install-source-retired'
        install_source.rename(retired)
        proof['installed_source_moved'] = True
        consumer = temporary / 'consumer'
        shutil.copytree(retired / 'tests/consumers/wave2', consumer)
        contracts = retired / 'tests/test_editable_memory.nim'
        if contracts.exists():
            shutil.copy2(contracts, consumer / 'memory_author.nim')
        programs = [('quickstart', 'quickstart.nim', 'PASS quickstart: 42'),
                    ('memory-only', 'memory_only.nim', 'PASS memory-only'),
                    ('memory', 'memory_contracts.nim', 'PASS memory contracts'),
                    ('memory-author', 'memory_author.nim', '[OK]')]
        for name, program, marker in [('runtime', 'runtime_contracts.nim', 'PASS shared runtime contracts'),
                                      ('mcp', 'mcp_contracts.nim', 'PASS MCP contracts'),
                                      ('delegation', 'delegation_contracts.nim', 'PASS delegation contracts'),
                                      ('composed', 'composed.nim', 'PASS composed wave2')]:
            if (consumer / program).exists():
                programs.append((name, program, marker))
        if args.only:
            programs = [item for item in programs if item[0] == args.only]
            assert programs, 'Requested consumer not committed in tested snapshot'
        for profile, flags in [('offline', ['-d:nimagentProfile=offline', '-u:ssl']),
                               ('standard', ['-d:ssl'])]:
            for name, program, marker in programs:
                path = consumer / program
                imports = sorted(set(re.findall(r'\bnimagent(?:/[A-Za-z0-9_/]+)?', '\n'.join(
                    line for line in path.read_text().splitlines() if line.startswith('import ')))))
                assert set(imports) <= {'nimagent', 'nimagent/context', 'nimagent/memory', 'nimagent/mcp', 'nimagent/delegation'}, imports
                binary = consumer / f'{profile}-{name}'
                log, compiled = run(['nim', 'c', '--processing:filenames', '--listFullPaths:on', *flags,
                    f'--nimblePath:{nimble / "pkgs2"}', f'--nimcache:{temporary / (profile + "-" + name)}',
                    f'-o:{binary}', program], consumer, env)
                output, elapsed = run([binary], consumer, env)
                assert marker in output, output
                if name == 'memory-author':
                    assert output.count('[OK]') == 5 and '[FAILED]' not in output, output
                modules = sorted(set(re.findall(r'import: (.+\.nim) \[Processing\]', log)))
                sdk = sorted(str(Path(item).relative_to(installed)) for item in modules if str(installed) in item)
                assert not any('sql_store.nim' in item or '/deep/' in item or '/lab/' in item or 'codezero/agent_app.nim' in item for item in sdk), sdk
                for extension, namespace in [('memory', 'nimagent/memory/editable.nim'), ('mcp', 'nimagent/mcp.nim'), ('delegation', 'nimagent/delegation.nim')]:
                    if name == 'quickstart' or (name != 'composed' and not name.startswith(extension)):
                        assert namespace not in sdk, f'unused {extension}: {sdk}'
                if name == 'memory-only':
                    assert 'nimagent/agent.nim' not in sdk and 'nimagent/core/runtime.nim' not in sdk, sdk
                if profile == 'offline':
                    assert not any('httpclient' in item or 'openssl' in item for item in modules), modules
                    assert 'nimagent/memory/vector_memory.nim' not in sdk, sdk
                linked, _ = run(['ldd', binary], consumer, env)
                if profile == 'offline':
                    assert 'libssl' not in linked and 'libsqlite' not in linked, linked
                proof['checks'].append({'name': name, 'profile': profile, 'explicit_sdk_imports': imports,
                    'sdk_module_count': len(sdk), 'total_module_count': len(modules), 'sdk_modules': sdk,
                    'binary_bytes': binary.stat().st_size, 'compile_seconds': compiled, 'run_seconds': elapsed,
                    'output': output.strip(), 'linked': linked.strip(), 'exit_code': 0,
                    'consumer_sha256': hashlib.sha256(path.read_bytes()).hexdigest()})
                print(f'PASS {profile}/{name}: SDK imports={len(imports)} modules={len(sdk)}/{len(modules)}', flush=True)
    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(json.dumps(proof, indent=2) + '\n')
    print('PASS installed external wave2 consumers:', args.report)


if __name__ == '__main__':
    main()
