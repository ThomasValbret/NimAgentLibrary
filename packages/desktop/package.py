"""Package already compiled x86-64 applications. No downloads or build-time secrets."""
import argparse
from pathlib import Path
import shutil
import struct
import subprocess
import tarfile
import tempfile
import zipfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
APP = "NimAgent-Desktop"
VERSION = "0.1.0"


def copy(source, destination, executable=False):
    destination.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, destination)
    destination.chmod(0o755 if executable else 0o644)


def manual(path, args):
    copy(HERE / "LISEZ-MOI.txt", path / "LISEZ-MOI.txt")
    for name in ("fleet.json", "fleet-relay.json"):
        copy(ROOT / "examples/remote" / name, path / "exemples" / name)
    for name in ("LICENSE", "NOTICE"):
        copy(ROOT / name, path / name)
    copy(args.nim_license, path / "Nim-LICENSE.txt")


def linux(tmp, args):
    app = tmp / APP
    manual(app, args)
    copy(args.binary, app / "NimAgent", True)
    with tarfile.open(args.out / f"{APP}-Linux-x64.tar.gz", "w:gz") as archive:
        archive.add(app, arcname=APP)
    if not args.deb:
        return
    root = tmp / "deb"
    share = root / "usr/share"
    doc = share / "doc/nimagent-desktop"
    manual(doc, args)
    copy(args.binary, root / "usr/bin/nimagent-desktop", True)
    copy(HERE / "nimagent-desktop.desktop", share / "applications/nimagent-desktop.desktop")
    copy(HERE / "nimagent-desktop.svg", share / "icons/hicolor/scalable/apps/nimagent-desktop.svg")
    (root / "DEBIAN").mkdir()
    (root / "DEBIAN/control").write_text(f"""Package: nimagent-desktop
Version: {VERSION}-1
Architecture: amd64
Maintainer: NimAgentLibrary contributors <noreply@github.com>
Section: utils
Priority: optional
Depends: libc6 (>= 2.34), libgtk-3-0t64 | libgtk-3-0, libwebkit2gtk-4.1-0 (>= 2.40), libssl3t64 | libssl3, ca-certificates
Suggests: libsodium23
Description: NimAgent desktop fleet console
 Control agents, inspect telemetry and run model calibration in a native window.
""", encoding="utf-8")
    for directory in [root, *root.rglob("*")]:
        if directory.is_dir():
            directory.chmod(0o755)
    (root / "DEBIAN/control").chmod(0o644)
    subprocess.run(["dpkg-deb", "--root-owner-group", "--build", root,
                    args.out / f"nimagent-desktop_{VERSION}-1_amd64.deb"], check=True)


def windows(tmp, args):
    data = args.binary.read_bytes()
    pe = struct.unpack_from("<I", data, 60)[0]
    # Check machine, PE32+ and GUI subsystem so a console build cannot ship by mistake.
    if (data[:2] != b"MZ" or data[pe:pe+6] != b"PE\0\0\x64\x86" or
            struct.unpack_from("<H", data, pe+24)[0] != 0x20b or
            struct.unpack_from("<H", data, pe+24+68)[0] != 2):
        raise SystemExit("Expected a Windows x64 GUI executable")
    app = tmp / APP
    manual(app, args)
    copy(args.binary, app / "NimAgent.exe", True)
    copy(args.webview / "build/native/x64/WebView2Loader.dll", app / "WebView2Loader.dll")
    copy(args.webview / "LICENSE.txt", app / "WebView2-LICENSE.txt")
    for lib in ("libssl-3-x64.dll", "libcrypto-3-x64.dll"):
        copy(args.openssl / "bin" / lib, app / lib)
    copy(args.openssl / "share/licenses/openssl/LICENSE", app / "OpenSSL-LICENSE.txt")
    copy(args.ca, app / "cacert.pem")
    copy(args.mpl, app / "Mozilla-MPL-2.0.txt")
    with zipfile.ZipFile(args.out / f"{APP}-Windows-x64.zip", "w", zipfile.ZIP_DEFLATED) as archive:
        for path in sorted(app.rglob("*")):
            if path.is_file():
                archive.write(path, path.relative_to(tmp))


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--out", type=Path, default=Path("build/desktop"))
    cli.add_argument("--nim-license", type=Path, required=True)
    cli.add_argument("binary", type=Path)
    targets = cli.add_subparsers(dest="target", required=True)
    targets.add_parser("linux").add_argument("--deb", action="store_true")
    win = targets.add_parser("windows")
    for key in ("webview", "openssl", "ca", "mpl"):
        win.add_argument("--" + key, type=Path, required=True)
    args = cli.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as temp:
        (linux if args.target == "linux" else windows)(Path(temp), args)
