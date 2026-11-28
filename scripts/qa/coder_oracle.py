"""Prepare or verify the local repository used for the paid coding evaluation. No API calls."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile


FILES = {
    "Makefile": "check:\n\tcc -std=c11 -Wall -Werror -Isrc -fsyntax-only src/*.c\n",
    "AGENTS.md": "Preserve the public interface. Verify the build before and after edits. Report the observed diff.\n",
    "README.md": "A small label printer. The public conversion returns an offset-adjusted reading.\n",
    "src/scale.h": "int scale_reading(int raw);\n",
    "src/scale.c": '#include "scale.h"\n\nint scale_reading(int raw) {\n    return raw + 2\n}\n',
    "src/label.c": '#include <stdio.h>\n#include "scale.h"\n\nint main(void) {\n    printf("%d\\n", scale_reading(40));\n    return 0;\n}\n',
}
TARGET = "src/scale.c"
EXPECTED = FILES[TARGET].replace("return raw + 2\n", "return raw + 2;\n")


def command(repo, *args):
    return subprocess.run(args, cwd=repo, capture_output=True, text=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("operation", choices=["prepare", "verify"])
    parser.add_argument("repo", type=Path)
    args = parser.parse_args()
    repo = args.repo.resolve()
    if args.operation == "prepare":
        repo.mkdir(mode=0o700)
        for name, content in FILES.items():
            path = repo / name
            path.parent.mkdir(exist_ok=True)
            path.write_text(content)
        for cmd in (["git", "init", "-q"], ["git", "add", "."],
                    ["git", "-c", "user.name=Fixture", "-c", "user.email=test@localhost", "commit", "-qm", "baseline"]):
            command(repo, *cmd).check_returncode()
        build = command(repo, "make", "check")
        assert build.returncode and TARGET in build.stderr and "error:" in build.stderr
        print(json.dumps({"base": command(repo, "git", "rev-parse", "HEAD").stdout.strip(),
                          "expected_sha256": hashlib.sha256(EXPECTED.encode()).hexdigest(),
                          "expected_output": "42\n", "before": build.returncode, "diagnostic": build.stderr}))
    else:
        exact = all((repo / name).read_bytes() == (EXPECTED if name == TARGET else content).encode()
                    for name, content in FILES.items())
        paths = command(repo, "git", "status", "--porcelain").stdout
        result = {"exact": exact, "changes": paths, "diff": command(repo,"git","diff","--no-ext-diff").stdout}
        if exact and paths.splitlines() == [" M " + TARGET]:
            build = command(repo, "make", "check")
            result["after"] = build.returncode
            build.check_returncode()
            with tempfile.TemporaryDirectory() as tmp:
                binary = str(Path(tmp) / "label")
                command(repo, "cc", "src/label.c", TARGET, "-o", binary).check_returncode()
                result["output"] = command(repo, binary).stdout
        print(json.dumps(result))
        return 0 if result.get("output") == "42\n" else 1


if __name__ == "__main__":
    raise SystemExit(main())
