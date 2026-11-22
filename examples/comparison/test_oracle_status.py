"""Pure contract checks for backend outcomes before public reproduction is recorded."""
import tempfile
from pathlib import Path
from unittest.mock import patch
from verify import verify

with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    for timed_out, overflow, exit_code, expected in [
        (True,False,1,2),(False,True,1,2),(False,False,125,1),(False,False,0,1)]:
        with patch("verify.confined", return_value={"timedOut":timed_out,
                   "outputLimitExceeded":overflow,"exitCode":exit_code,"outputB64":""}):
            assert verify(root,None,root/"gateway",root/"receipts") == expected
print("PASS candidate, early exit and infrastructure outcomes")
