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
import sys
import tarfile
import tempfile
import time

from consumer_isolation import assert_memory_isolated, assert_delegation_isolated, linked_entrypoints

ROOT = Path(__file__).resolve().parents[1]


def check_author_contracts(path, output, interop_server):
    # These installed consumers are copies of the author suites at --revision.
    expected = set(re.findall(r'^\s*test "([^"\n]+)":\s*$', path.read_text(), re.M))
    if sys.platform != 'linux':
        expected.discard('confirmed close includes the exit status of a threaded server')
    optional = {'independent reference filesystem server reads the expected local bytes'}
    allowed_skips = expected & optional if not interop_server else set()
    passed = re.findall(r'^\s*\[OK\] (.+)$', output, re.M)
    skipped = re.findall(r'^\s*\[SKIPPED\] (.+)$', output, re.M)
    assert expected and sorted(passed) == sorted(expected - allowed_skips), output
    assert sorted(skipped) == sorted(allowed_skips) and '[FAILED]' not in output, output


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
    parser.add_argument('--interop-server', type=Path, help='Explicit installed independent server-filesystem JS; never installs npm automatically')
    parser.add_argument('--only', choices=['quickstart', 'runtime', 'memory-only', 'memory', 'memory-author', 'mcp', 'mcp-author', 'delegation', 'delegation-author', 'delegation-subagent', 'composed'])
    args = parser.parse_args()
    source_repo = args.source_repo.resolve()
    env = os.environ.copy()
    for key in list(env):
        if key.endswith('API_KEY') or key.startswith('NIMAGENT_COSTS_'):
            env.pop(key)
    if args.interop_server:
        assert args.interop_server.is_file(), 'Independent MCP JS must exist'
        env['NIMAGENT_MCP_FILESYSTEM_JS'] = str(args.interop_server.resolve())
    else:
        env.pop('NIMAGENT_MCP_FILESYSTEM_JS', None)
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
        nimble.mkdir()
        (nimble / 'packages_official.json').write_text('[]\n')
        run(['nimble', '--offline', '--useSystemNim', f'--nimbleDir:{nimble}', '-y', 'install'], install_source, env)
        installed = next((nimble / 'pkgs2').glob('nimagent-*/nimagent.nim')).parent
        retired = temporary / 'install-source-retired'
        install_source.rename(retired)
        proof['installed_source_moved'] = True
        consumer = temporary / 'consumer'
        shutil.copytree(retired / 'tests/consumers/wave2', consumer)
        for original, target in [('test_editable_memory.nim', 'memory_author.nim'),
                                 ('test_mcp_client.nim', 'mcp_author.nim'),
                                 ('test_bounded_delegation.nim', 'delegation_author.nim')]:
            contracts = retired / 'tests' / original
            if contracts.exists():
                shutil.copy2(contracts, consumer / target)
        if (retired / 'tests/fixtures/mcp').exists():
            shutil.copytree(retired / 'tests/fixtures/mcp', consumer / 'fixtures/mcp')
        proof['independent_mcp_requested'] = bool(args.interop_server)
        if args.interop_server:
            node, _ = run(['node', '--version'], consumer, env)
            package = json.loads((retired / 'tests/fixtures/mcp/independent/package.json').read_text())
            server_package = args.interop_server.resolve().parents[1]
            node_modules = server_package.parent.parent
            actual = {}
            for name, expected in package['dependencies'].items():
                installed_package = json.loads((node_modules / name / 'package.json').read_text())
                actual[name] = installed_package['version']
                assert actual[name] == expected, f'Independent package {name}: {actual[name]} != {expected}'
            expected_lock = hashlib.sha256((retired / 'tests/fixtures/mcp/independent/package-lock.json').read_bytes()).hexdigest()
            actual_lock = hashlib.sha256((node_modules.parent / 'package-lock.json').read_bytes()).hexdigest()
            assert actual_lock == expected_lock, 'Independent installation must use the committed exact npm lock'
            assert int(node.strip().lstrip('v').split('.')[0]) >= 22, 'Independent fixture requires qualified Node >=22'
            proof['independent_mcp_runtime'] = {'node': node.strip(), 'packages': actual, 'lock_sha256': actual_lock,
                'entrypoint_sha256': hashlib.sha256(args.interop_server.read_bytes()).hexdigest()}
        programs = [('quickstart', 'quickstart.nim', 'PASS quickstart: 42'),
                    ('memory-only', 'memory_only.nim', 'PASS memory-only'),
                    ('memory', 'memory_contracts.nim', 'PASS memory contracts'),
                    ('memory-author', 'memory_author.nim', '[OK]')]
        for name, program, marker in [('runtime', 'runtime_contracts.nim', 'PASS shared runtime contracts'),
                                      ('mcp', 'mcp_contracts.nim', 'PASS MCP contracts'),
                                      ('mcp-author', 'mcp_author.nim', '[OK]'),
                                      ('delegation-author', 'delegation_author.nim', '[OK]'),
                                      ('delegation', 'delegation_contracts.nim', 'PASS delegation contracts'),
                                      ('delegation-subagent', 'subagent.nim', 'PASS subagent constructor'),
                                      ('composed', 'composed.nim', 'PASS composed wave2')]:
            if (consumer / program).exists():
                programs.append((name, program, marker))
        if not args.only:
            assert len(programs) == 11, 'Complete wave2 acceptance requires every committed extension and composition consumer'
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
                if name.endswith('-author'):
                    check_author_contracts(path, output, args.interop_server)
                if name == 'mcp' and args.interop_server:
                    assert 'PASS independent MCP filesystem' in output, output
                modules = sorted(set(re.findall(r'import: (.+\.nim) \[Processing\]', log)))
                sdk = sorted(str(Path(item).relative_to(installed)) for item in modules if str(installed) in item)
                assert sdk and all(name + '.nim' in sdk for name in imports), f'Public entrypoints must resolve in the isolated installed package: {imports} / {sdk}'
                assert not any('sql_store.nim' in item or '/deep/' in item or '/lab/' in item or 'codezero/agent_app.nim' in item for item in sdk), sdk
                if name == 'quickstart' or (name != 'composed' and not name.startswith('memory')):
                    assert_memory_isolated(profile, sdk, binary)
                if name == 'quickstart' or (name != 'composed' and not name.startswith('mcp')):
                    assert 'nimagent/mcp.nim' not in sdk, f'unused MCP: {sdk}'
                if name == 'quickstart' or (name != 'composed' and not name.startswith('delegation')):
                    assert_delegation_isolated(profile, sdk, binary)
                if name.startswith('delegation'):
                    assert linked_entrypoints(binary, ['newDelegator','startDelegation']), 'delegation control must link a real lifecycle'
                if name == 'memory-only':
                    assert linked_entrypoints(binary, ['createMemory']), 'symbol inspection must see a declared memory mutation'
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
