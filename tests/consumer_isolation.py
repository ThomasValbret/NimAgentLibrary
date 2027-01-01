"""Installed-consumer isolation: distinguish semantic imports from activation.

Nim eagerly processes the standard facade's exported constructors and their
shared polymorphic store methods. An unused declaration must not link its
activation/mutation entrypoints; the stripped profiles still exclude the
whole optional source module. MCP is an independent import; delegation is exposed in the standard façade.
"""
import re
import subprocess


def linked_entrypoints(binary, names):
    # These Linux acceptance suites already require ldd. Use the actual
    # unstripped executable rather than infer runtime activation from imports.
    symbols = subprocess.check_output(["nm", "--defined-only", str(binary)], text=True)
    pattern = re.compile(r"^(?:" + "|".join(map(re.escape, names)) + r")(?:_u\d+)?__")
    return [line.split()[-1] for line in symbols.splitlines()
            if line.split() and pattern.match(line.split()[-1])]


def assert_absent_entrypoints(binary, names):
    linked = linked_entrypoints(binary, names)
    assert not linked, f"undeclared extension linked: {linked}"


def assert_memory_isolated(profile, sdk, binary):
    assert "nimagent/memory.nim" not in sdk, "unused public memory extension"
    if profile == "standard" and "nimagent/context/documentary_module.nim" in sdk:
        # The documentary constructor uses the shared revisioned source
        # substrate. This is not a request to attach a documentary store or
        # grant the editable-memory API. Check the activation paths directly.
        assert_absent_entrypoints(binary, ["openMemory", "createMemory", "updateMemory",
            "withdrawMemory", "invalidateMemory", "observeMemorySource",
            "markMemorySourcesUnavailable", "documentaryModule", "attachDocumentary",
            "attachLiveDocumentary"])
    else:
        assert "nimagent/memory/editable.nim" not in sdk, "unused editable memory implementation"


def assert_work_isolated(profile, sdk, binary):
    if profile == "standard" and "nimagent/recipes.nim" in sdk:
        assert_absent_entrypoints(binary, ["workModule", "workspaceModule",
            "projectEditModule", "projectSearchModule", "bindWorkTools",
            "newWorkTools", "newProjectTools", "installDiscovery", "installRetrieval"])
    else:
        assert "nimagent/tools/work_tools.nim" not in sdk, "unused work implementation"


def assert_delegation_isolated(profile, sdk, binary):
    if profile == "standard":
        # The public API is visible, but no child lifecycle may link unless a
        # consumer explicitly declares or constructs a delegation.
        assert_absent_entrypoints(binary, ["newDelegator", "newSubagent",
            "startDelegation", "subagentModule", "resumeDelegation"])
    else:
        assert "nimagent/delegation.nim" not in sdk, "unused delegation extension"
        assert not any(item.startswith("nimagent/delegation/") for item in sdk)
