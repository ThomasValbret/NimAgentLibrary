#!/usr/bin/env python3
"""Check current documentation navigation, pinned examples, and wiki source."""
from pathlib import Path
import re
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts/docs"))
from sync_wiki import MARKER, PAGES, stage_pages

# Check only the maintained navigation/reference surface, not historical
# receipts or legacy example anchors. Technical guides remain separately tested.
FILES = ("README.md", "CONTRIBUTING.md", "ROADMAP.md", "docs/README.md",
         "docs/README.fr.md", "docs/DEVOPS.md", "docs/sdk_capabilities.md",
         "docs/sdk_capabilities.fr.md", "docs/wiki-maintenance.md",
         "docs/architecture/README.md", "docs/contracts/README.md",
         "docs/contracts/runtime.md", "docs/recipes/README.md", "docs/qa/README.md",
         "docs/archive/README.md")
LINK = re.compile(r"(?<!!)\[[^\]\n]*\]\(([^)\s]+)\)")


def marked(text, marker, language):
    found = re.search(r"<!-- " + re.escape(marker) + r" -->\s*"
                      + r"\x60\x60\x60" + language + r"\n(.*?)\n\x60\x60\x60",
                      text, re.S)
    assert found, marker
    return found.group(1).strip()


def main():
    files = [ROOT / path for path in FILES]
    files += sorted((ROOT / "docs/guides").glob("*.md"))
    files += sorted((ROOT / "docs/reference").glob("*.md"))
    for path in files:
        text = path.read_text(encoding="utf-8")
        for link in LINK.findall(text):
            if "://" in link or link.startswith(("mailto:", "#")):
                continue
            local = link.split("#", 1)[0]
            if local and not (path.parent / local).exists():
                raise AssertionError(f"Broken local documentation link: {path.relative_to(ROOT)} -> {link}")
    index = (ROOT / "docs/reference/module-index.md").read_text(encoding="utf-8")
    indexed = {link.removeprefix("../../") for link in LINK.findall(index)
               if link.startswith("../../src/") and link.endswith(".nim")}
    sources = {p.relative_to(ROOT).as_posix() for p in (ROOT / "src").rglob("*.nim")}
    assert indexed == sources, ("update module-index.md", sorted(sources ^ indexed))
    assert f"**{len(sources)} Nim source files**" in index, "update source file count"
    guide = (ROOT / "docs/getting_started.md").read_text(encoding="utf-8")
    readme = (ROOT / "README.md").read_text(encoding="utf-8")
    for example in ("first_run", "first_tool", "checked_tool"):
        source = (ROOT / "examples/start" / (example + ".nim")).read_text(encoding="utf-8").strip()
        marker = "sdk-start-" + example
        for language in ("sdk.md", "sdk.fr.md"):
            manual = (ROOT / "docs/guides" / language).read_text(encoding="utf-8")
            assert marked(manual, marker, "nim") == source, (language, marker)
        if example == "first_run":
            assert marked(readme, marker, "nim") == source, marker
    assert marked(guide, "sdk-revision-select", "bash") == marked(readme, "sdk-revision-select", "bash")
    for marker in ("sdk-consumer-program", "sdk-consumer-manifest"):
        assert marked(guide, marker, "nim") in readme, marker
    version = re.search(r'^version\s*=\s*"([^"]+)"',
                        (ROOT / "nimagent.nimble").read_text(encoding="utf-8"), re.M).group(1)
    assert f"**{version}**" in readme and f"**{version}**" in guide
    assert f'requires "nimagent == {version}"' in readme
    wiki = ROOT / "docs/wiki"
    assert {p.name for p in wiki.glob("*.md")} == set(PAGES)
    for name in PAGES:
        assert MARKER in (wiki / name).read_text(encoding="utf-8")
    with tempfile.TemporaryDirectory(prefix="wiki-check-") as tmp:
        target = Path(tmp)
        (target / "Unrelated.md").write_text("preserve", encoding="utf-8")
        (target / "Home.md").write_text("old home", encoding="utf-8")
        try:
            stage_pages(wiki, target)
        except ValueError:
            pass
        else:
            raise AssertionError("Unmarked wiki page overwritten")
        assert (target / "Home.md").read_text(encoding="utf-8") == "old home"
        assert not (target / "_Sidebar.md").exists()
        assert len(stage_pages(wiki, target, adopt=True)) == len(PAGES)
        assert not stage_pages(wiki, target)
        assert (target / "Unrelated.md").read_text(encoding="utf-8") == "preserve"
    print("PASS: documentation navigation, pinned consumer snippets, wiki safe staging")


if __name__ == "__main__":
    main()
