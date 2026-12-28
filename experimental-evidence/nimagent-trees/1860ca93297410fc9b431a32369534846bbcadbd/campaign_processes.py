"""Linux process identities used to stop only this campaign's owned processes.

This module never scans credentials or signals a process on a PID alone. The
boot ID and start tick distinguish PID reuse; a recorded group must still have
the same leader before a group signal is sent.
"""
from __future__ import annotations

import os
from pathlib import Path
import signal
import time


def inherited_lock_fd():
    """The bridge passes a locked descriptor, never a secret, to its children."""
    value = os.environ.get("NIMAGENT_CAMPAIGN_LOCK_FD", "")
    if not value.isdecimal():
        return None
    fd = int(value)
    if fd < 3:
        return None
    try:
        os.fstat(fd)
    except OSError:
        return None
    return fd


def inherited_capacity_fds():
    """Forward only open Omnitest lease descriptors to owned subprocesses."""
    raw = os.environ.get("OMNITEST_CAPACITY_FDS", "")
    if not raw:
        return ()
    parts = raw.split(",")
    if len(parts) > 64 or any(not part.isascii() or not part.isdecimal() for part in parts):
        raise ValueError("Invalid execution capacity descriptor grant")
    descriptors = tuple(int(part) for part in parts)
    if len(set(descriptors)) != len(descriptors) or any(fd < 3 for fd in descriptors):
        raise ValueError("Invalid execution capacity descriptor grant")
    for fd in descriptors:
        os.fstat(fd)
    return descriptors


def identity(pid):
    if type(pid) is not int or pid <= 1:
        return None
    try:
        text = Path(f"/proc/{pid}/stat").read_text()
        fields = text[text.rfind(")") + 2:].split()
        return {"pid": pid, "boot_id": Path("/proc/sys/kernel/random/boot_id").read_text().strip(),
                "start_ticks": int(fields[19]), "pgid": int(fields[2]), "state": fields[0]}
    except (OSError, ValueError, IndexError):
        return None


def alive(record):
    if not isinstance(record, dict):
        return False
    current = identity(record.get("pid"))
    return bool(current and current["state"] not in {"Z", "X"} and
                all(current.get(key) == record.get(key) for key in ("pid", "boot_id", "start_ticks", "pgid")))


def signal_owned(record, sig=signal.SIGINT):
    if not alive(record):
        return False
    if record["pgid"] == record["pid"]:
        os.killpg(record["pid"], sig)
    else:
        os.kill(record["pid"], sig)
    return True


def stop_owned(records, *, seconds=5.0):
    """Try orderly interruption, then bound termination without reusing a PID.

    Workers have independent sessions. Callers must pass their durable
    identities as well as that of the controller/gateway thread owner.
    """
    records = [row for row in records if isinstance(row, dict)]
    for sig, duration in ((signal.SIGINT, seconds), (signal.SIGTERM, 1.0), (signal.SIGKILL, 1.0)):
        for row in records:
            try:
                signal_owned(row, sig)
            except ProcessLookupError:
                pass
        until = time.monotonic() + duration
        while any(alive(row) for row in records) and time.monotonic() < until:
            time.sleep(0.05)
        if not any(alive(row) for row in records):
            return True
    return not any(alive(row) for row in records)
