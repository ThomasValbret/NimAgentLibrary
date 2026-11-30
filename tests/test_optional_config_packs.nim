## DEM-6: distinct skills / prompts / profiles config packs (no 2nd autonomous loop).
import std/[os, strutils, unittest]
import ../src/nimagent/skills/config_packs

suite "Optional config packs (DEM-6)":
  let root = "tests/fixtures/optional_tools"

  test "loads three distinct roots without merging":
    let packs = loadDistinctConfigPacks(ConfigPackRoots(
      skills: root / "skills",
      prompts: root / "prompts",
      profiles: root / "profiles"
    ))
    check packs.skills.skills.len == 1
    check packs.skills.getSkill("demo").contains("config packs")
    check packs.prompts.entries.len == 1
    check packs.prompts.getPrompt("reviewer").contains("reviewer")
    check packs.profiles.profiles.len == 1
    check packs.profiles.getProfile("coder").instructions.contains("Nim")
    # Skills prompt block must not swallow role prompts / profiles
    let skillBlock = packs.skills.getSkillPrompt()
    check "reviewer" notin skillBlock
    check "Write careful Nim" notin skillBlock
    check "coder" in packs.profiles.profileIds()
    check "reviewer" in packs.prompts.promptNames()
