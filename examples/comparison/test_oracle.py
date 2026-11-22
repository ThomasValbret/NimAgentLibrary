"""Test the black-box verifier on development fixtures, including a premature exit."""
import json
import tempfile
from pathlib import Path
from verify import verify

spec = {"module":"example","functions":{"square":["int"]},
        "cases":[{"op":"square","args":[7],"expected":49},{"op":"square","args":[3],"expected":9}]}
with tempfile.TemporaryDirectory(prefix="nimagent-development-") as directory:
    root = Path(directory)
    root.chmod(0o755)
    for label, source, expected in [
        ("wrong", "func square*(x:int): int = x + x", 1),
        ("early", "quit(0)\nfunc square*(x:int): int = 0", 1),
        ("correct", "func square*(x:int): int = x * x", 0)]:
        (root / "example.nim").write_text(source + "\n")
        result = verify(root, spec)
        print(label, result, flush=True)
        assert result == expected
