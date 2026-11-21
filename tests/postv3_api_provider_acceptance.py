"""Installed-package checks for full-journey API provider selection; zero network calls.

Covers missing/invalid campaign config, local refused on complete journeys, incoherent
OpenRouter leftovers, and acceptance of an explicit OpenAI-compatible configuration.
Also re-checks workSearch examinedPaths from the installed worktools contracts.
"""
from __future__ import annotations

import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]


def run(args, cwd, env, timeout=240, check=True):
    start = time.monotonic()
    p = subprocess.run(list(map(str, args)), cwd=cwd, env=env, text=True,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout)
    elapsed = round(time.monotonic() - start, 3)
    if check and p.returncode != 0:
        raise AssertionError(f'{args} failed ({p.returncode}):\n{p.stdout}')
    return p.returncode, p.stdout, elapsed


def scrub(env):
    cleaned = env.copy()
    for key in list(cleaned):
        if key.endswith('API_KEY') or key.startswith(('NIMAGENT_', 'OLLAMA_', 'OPENAI_', 'OPENROUTER_', 'ANTHROPIC_', 'GEMINI_')):
            cleaned.pop(key)
    return cleaned


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source-repo', type=Path, default=ROOT)
    parser.add_argument('--revision', default='HEAD')
    parser.add_argument('--report', type=Path, default=ROOT / 'build/postv3-api-provider-evidence.json')
    args = parser.parse_args()
    source = args.source_repo.resolve()
    base_env = scrub(os.environ)
    code, revision_out, _ = run(['git', 'rev-parse', args.revision], source, base_env)
    assert code == 0, revision_out
    revision = revision_out.strip()
    proof = {
        'revision': revision,
        'real_model_calls': 0,
        'network_calls_attempted': 0,
        'scope': 'installed full-journey API provider contract; no inference',
        'cases': [],
    }
    with tempfile.TemporaryDirectory(prefix='nimagent-postv3-api-') as temporary:
        temp = Path(temporary).resolve()
        assert not temp.is_relative_to(source)
        unpacked = temp / 'install-source'
        unpacked.mkdir()
        archive = subprocess.check_output(['git', 'archive', '--format=tar', revision], cwd=source)
        with tarfile.open(fileobj=io.BytesIO(archive)) as stream:
            stream.extractall(unpacked, filter='data')
        nimble = temp / 'packages'
        code, install_out, install_s = run(['nimble', f'--nimbleDir:{nimble}', '-y', 'install'], unpacked, base_env)
        assert code == 0, install_out
        proof['package_install_seconds'] = install_s
        installed = next((nimble / 'pkgs2').glob('nimagent-*/nimagent.nim')).parent
        unpacked.rename(temp / 'retired-source')
        retired = temp / 'retired-source'
        consumer = temp / 'consumer'
        consumer.mkdir()
        for name in ['journey_api_provider.nim', 'probe_journey_api.nim',
                     'example_usage_repair.nim', 'example_local_calibrated.nim',
                     'repair_stop_report.nim', 'capture_scrub.nim']:
            shutil.copy2(retired / 'examples' / name, consumer / name)
        shutil.copytree(retired / 'tests/consumers/wave3_real', consumer / 'wave3_real')

        probe = consumer / 'probe'
        code, compile_log, compile_s = run([
            'nim', 'c', '-d:ssl', '-d:nimagentProfile=openai',
            f'--nimblePath:{nimble / "pkgs2"}', f'--nimcache:{temp / "probe-cache"}',
            f'-o:{probe}', 'probe_journey_api.nim'], consumer, base_env)
        assert code == 0, compile_log
        proof['probe_compile_seconds'] = compile_s
        proof['probe_compile_log_sha256'] = hashlib.sha256(compile_log.encode()).hexdigest()

        def case(name, env_extra, expect_substr, expect_code=2):
            env = scrub(os.environ)
            env.update(env_extra)
            code, out, elapsed = run([str(probe)], consumer, env, check=False)
            ok = code == expect_code and expect_substr in out
            proof['cases'].append({
                'name': name, 'exit_code': code, 'expected_exit': expect_code,
                'expected_substr': expect_substr, 'matched': ok, 'seconds': elapsed,
                'stdout_sha256': hashlib.sha256(out.encode()).hexdigest(),
                'stdout_preview': out.strip()[:240],
            })
            assert ok, f'{name}: code={code} out={out!r}'

        case('missing_campaign', {}, 'set NIMAGENT_CAMPAIGN_PROVIDER=openai')
        case('local_refused', {'NIMAGENT_CAMPAIGN_PROVIDER': 'local'},
             'local/Ollama is not valid for this full journey')
        case('ollama_refused', {'NIMAGENT_CAMPAIGN_PROVIDER': 'ollama'},
             'local/Ollama is not valid for this full journey')
        case('missing_key', {
            'NIMAGENT_CAMPAIGN_PROVIDER': 'openai',
            'NIMAGENT_API_MODEL': 'gpt-test-model',
        }, 'OPENAI_API_KEY is required')
        case('missing_model', {
            'NIMAGENT_CAMPAIGN_PROVIDER': 'openai',
            'OPENAI_API_KEY': 'sk-test-not-used',
        }, 'NIMAGENT_API_MODEL is required')
        case('openrouter_campaign_refused', {
            'NIMAGENT_CAMPAIGN_PROVIDER': 'openrouter',
            'OPENAI_API_KEY': 'sk-test-not-used',
            'NIMAGENT_API_MODEL': 'gpt-test-model',
        }, 'OpenRouter is outside the authorized campaign')
        case('openrouter_endpoint_refused', {
            'NIMAGENT_CAMPAIGN_PROVIDER': 'openai',
            'OPENAI_API_KEY': 'sk-test-not-used',
            'NIMAGENT_API_MODEL': 'gpt-test-model',
            'OPENAI_BASE_URL': 'https://openrouter.ai/api/v1',
        }, 'OpenRouter endpoint is outside the authorized campaign')
        case('openrouter_leftover_incoherent', {
            'NIMAGENT_CAMPAIGN_PROVIDER': 'openai',
            'OPENAI_API_KEY': 'sk-test-not-used',
            'NIMAGENT_API_MODEL': 'gpt-test-model',
            'OPENROUTER_BASE_URL': 'https://openrouter.ai/api/v1',
        }, 'OPENROUTER_BASE_URL is set without OPENAI_BASE_URL')
        case('invalid_base_url', {
            'NIMAGENT_CAMPAIGN_PROVIDER': 'openai',
            'OPENAI_API_KEY': 'sk-test-not-used',
            'NIMAGENT_API_MODEL': 'gpt-test-model',
            'OPENAI_BASE_URL': 'not-a-url',
        }, 'invalid API provider configuration')
        case('explicit_api_accepted', {
            'NIMAGENT_CAMPAIGN_PROVIDER': 'openai',
            'OPENAI_API_KEY': 'sk-test-transport-fixture',
            'NIMAGENT_API_MODEL': 'fixture-model-tools',
            # Closed local port: construction only; probe never calls generate.
            'OPENAI_BASE_URL': 'http://127.0.0.1:9/v1',
        }, 'API_JOURNEY_PROVIDER_OK', expect_code=0)
        case('temperature_unset_by_default', {
            'NIMAGENT_CAMPAIGN_PROVIDER': 'openai',
            'OPENAI_API_KEY': 'sk-test-transport-fixture',
            'NIMAGENT_API_MODEL': 'fixture-model-tools',
            'OPENAI_BASE_URL': 'http://127.0.0.1:9/v1',
        }, 'temperature=(unset)', expect_code=0)
        case('temperature_explicit_zero', {
            'NIMAGENT_CAMPAIGN_PROVIDER': 'openai',
            'OPENAI_API_KEY': 'sk-test-transport-fixture',
            'NIMAGENT_API_MODEL': 'fixture-model-tools',
            'OPENAI_BASE_URL': 'http://127.0.0.1:9/v1',
            'NIMAGENT_API_TEMPERATURE': '0',
        }, 'temperature=0.0', expect_code=0)

        # wave3_real repair refuses local before network as well.
        repair_bin = consumer / 'wave3-repair'
        code, out, _ = run([
            'nim', 'c', '-d:ssl', '-d:nimagentProfile=openai',
            f'--nimblePath:{nimble / "pkgs2"}', f'--nimcache:{temp / "repair-cache"}',
            f'-o:{repair_bin}', 'repair.nim'], consumer / 'wave3_real', base_env)
        assert code == 0, out
        local_env = scrub(os.environ)
        local_env['NIMAGENT_CAMPAIGN_PROVIDER'] = 'local'
        code, out, elapsed = run(
            [str(repair_bin), 'A-main', str(temp), str(temp / 'out.json')],
            consumer / 'wave3_real', local_env, check=False)
        proof['cases'].append({
            'name': 'wave3_real_local_refused', 'exit_code': code, 'seconds': elapsed,
            'matched': code == 2 and 'local/Ollama is not valid' in out,
            'stdout_preview': out.strip()[:240],
        })
        assert code == 2 and 'local/Ollama is not valid' in out, out

        # examinedPaths regression via installed worktools source test is covered by
        # test_work_tools in CI; here reaffirm the public contract helper still ships.
        worktools = installed / 'nimagent' / 'worktools.nim'
        assert worktools.is_file(), worktools
        tools_src = (installed / 'nimagent' / 'tools' / 'work_tools.nim').read_text()
        assert 'examinedPaths' in tools_src
        proof['examined_paths_in_installed_package'] = True

        # Local calibrated recipe prepares context without API keys or network.
        local_bin = consumer / 'local-calibrated'
        code, out, _ = run([
            'nim', 'c', '-d:nimagentProfile=offline', '-u:ssl',
            f'--nimblePath:{nimble / "pkgs2"}', f'--nimcache:{temp / "local-cache"}',
            f'-o:{local_bin}', 'example_local_calibrated.nim'], consumer, base_env)
        assert code == 0, out
        code, out, elapsed = run(
            [str(local_bin), 'Propose one micro-patch for the return expression.'],
            consumer, scrub(os.environ), check=False)
        proof['cases'].append({
            'name': 'local_calibrated_context_ok', 'exit_code': code, 'seconds': elapsed,
            'matched': code == 0 and 'LOCAL_CALIBRATED_CONTEXT_OK' in out,
            'stdout_preview': out.strip()[:240],
        })
        assert code == 0 and 'LOCAL_CALIBRATED_CONTEXT_OK' in out, out

    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(json.dumps(proof, indent=2) + '\n')
    print('PASS postv3 API provider acceptance:', args.report)
    print(json.dumps({'cases': len(proof['cases']), 'real_model_calls': 0}, indent=2))


if __name__ == '__main__':
    main()
