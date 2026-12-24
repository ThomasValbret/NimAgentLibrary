"""Client for Omnitest's generic, on-demand named-resource lease protocol.

No provider credential enters the helper. The host chooses the executable,
state directory and limit; a frozen plan may name a pool, not raise its cap.
"""
from __future__ import annotations

import json
import os
from pathlib import Path
import re
import select
import subprocess
import time

NAME = re.compile(r"[A-Za-z][A-Za-z0-9_-]{0,63}\Z")


class ResourceUnavailable(ValueError):
    """No physical call may be made without the requested lease."""


def valid_pool(name):
    return isinstance(name, str) and NAME.fullmatch(name) is not None


def _environment(environ):
    return {key: environ[key] for key in ("PATH","HOME","USER","LOGNAME","LANG","LC_ALL","TMPDIR")
            if key in environ}


class Lease:
    def __init__(self, process):
        self.process = process

    def release(self):
        p, self.process = self.process, None
        if p is None:
            return
        if p.stdin:
            p.stdin.close()
        try:
            p.wait(timeout=2)
        except subprocess.TimeoutExpired:
            p.kill()
            p.wait()
        if p.stdout:
            p.stdout.close()


class ResourcePool:
    def __init__(self, name, seconds, environ=None):
        environ = os.environ if environ is None else environ
        if not valid_pool(name) or type(seconds) is not int or not 1 <= seconds <= 120:
            raise ResourceUnavailable("invalid_inference_pool")
        self.name, self.seconds = name, seconds
        exe = Path(environ.get("OMNITEST_LEASE_EXE",""))
        state = Path(environ.get("OMNITEST_LEASE_STATE",""))
        if not exe.is_absolute() or not exe.is_file() or not state.is_absolute() or not state.is_dir():
            raise ResourceUnavailable("inference_pool_unavailable")
        self.command = [str(exe),"--state",str(state),"lease",name]
        self.env = _environment(environ)

    def check(self):
        try:
            p = subprocess.run(self.command+["--check"], env=self.env, stdin=subprocess.DEVNULL,
                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, timeout=5)
            data = json.loads(p.stdout)
            if p.returncode or data.get("resource") != self.name or type(data.get("capacity")) is not int or not 1 <= data["capacity"] <= 64:
                raise ValueError()
            return data["capacity"]
        except (OSError,ValueError,TypeError,AttributeError,subprocess.TimeoutExpired):
            raise ResourceUnavailable("inference_pool_unavailable") from None

    def acquire(self, cancelled):
        if cancelled():
            raise ResourceUnavailable("inference_wait_cancelled")
        try:
            p = subprocess.Popen(self.command+["--wait-seconds",str(self.seconds)],
                env=self.env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL, text=True, close_fds=True)
        except OSError:
            raise ResourceUnavailable("inference_pool_unavailable") from None
        lease=Lease(p)
        deadline=time.monotonic()+self.seconds+3
        try:
            while not cancelled() and time.monotonic() < deadline:
                if select.select([p.stdout],[],[],.05)[0]:
                    if p.stdout.readline() == "granted\n" and p.poll() is None and not cancelled():
                        return lease
                    break
            raise ResourceUnavailable("inference_wait_cancelled" if cancelled() else "inference_resource_wait")
        except BaseException:
            lease.release()
            raise
