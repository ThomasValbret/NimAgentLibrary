"""Frozen synthetic catalogue oracles; never call a model or read a workspace.

The Nim worker independently implements this generator. Original case IDs and
canonical digests remain stable. Varied cases rotate both subject targets and
source filenames; a subject family remains in a single held-out fold.
"""
import hashlib
from click_panel import CASES as CLICK_CASES
import catalogue_multilingual_fixtures as multi

ORACLE = "catalogue-navigation/1"
CASES = ("catalogue-code", "catalogue-documents")
PRESSURE_CASES = tuple(case + "-pressure" for case in CASES)
VARIED_CASES = tuple(case + "-varied" for case in CASES)
LONG_CASES = tuple(case + "-long" for case in CASES)
MISSION_CASES = tuple(case + "-mission" for case in CASES)
NAVIGATION_CASES = ("catalogue-documents-navigation-mission",)
SINGLE_MISSION_CASES = MISSION_CASES + NAVIGATION_CASES
BASE_REPAIR_CASES = ("catalogue-code-repair", "catalogue-code-repair-clamp")
OBJECTIVE_REPAIR_CASES = ("catalogue-code-repair-contract", "catalogue-code-repair-contract-clamp")
MULTILINGUAL_REPAIR_CASES = multi.CASES
MISSION_REPAIR_CASES = multi.MISSION_CASES
ALL_MULTILINGUAL_REPAIR_CASES = MULTILINGUAL_REPAIR_CASES + MISSION_REPAIR_CASES
REPAIR_CASES = BASE_REPAIR_CASES + OBJECTIVE_REPAIR_CASES + ALL_MULTILINGUAL_REPAIR_CASES
STRUCTURED_CASES = LONG_CASES + SINGLE_MISSION_CASES
FAMILY_CASES = VARIED_CASES + STRUCTURED_CASES + REPAIR_CASES
ALL_CASES = CASES + PRESSURE_CASES + FAMILY_CASES
STAGES = ("initial", "reuse", "update")
LONG_STAGES = ("initial", "reuse", "explore_2", "explore_3", "update", "revisit_1", "revisit_2", "revisit_updated")

def stages_for(case):
    return ("initial",) if case in CLICK_CASES or case in SINGLE_MISSION_CASES + REPAIR_CASES else LONG_STAGES if case in LONG_CASES else STAGES

def update_index(case):
    # Mission runs have no orchestrated update. Keep an unused alternate
    # edition digest for the existing immutable two-edition plan contract.
    return 1 if case in CLICK_CASES or case in SINGLE_MISSION_CASES + REPAIR_CASES else stages_for(case).index("update")
PRESSURE_DECOYS = 48
SUBJECTS = ("amber", "birch", "cobalt", "dune", "elm", "frost",
            "garnet", "harbor", "iris", "juniper", "kite", "linden")


def repetition_family(case, repetition):
    """Same target subjects / type layout stay together in validation."""
    return (repetition - 1) % len(SUBJECTS) if case in FAMILY_CASES else None


def target_indices(case, repetition):
    shift = 5 * repetition_family(case, repetition) if case in FAMILY_CASES else 0
    sequence = (7, 2, 5, 9) if case in MISSION_REPAIR_CASES else (7, 2) if case in REPAIR_CASES else (7, 2, 5, 9) if case in SINGLE_MISSION_CASES else (7, 2, 5, 9, 7, 2, 5, 7) if case in LONG_CASES else (7, 2, 7)
    return tuple((i + shift) % len(SUBJECTS) for i in sequence)


def source_name(case, index, repetition, *, noise=False):
    extension = multi.EXTENSIONS[multi.variant(case)[0]] if case in ALL_MULTILINGUAL_REPAIR_CASES else ".nim" if case.startswith("catalogue-code") else ".txt"
    if case in FAMILY_CASES:
        # A bijection of all 60 slots; vary placement independently of subject.
        # Multipliers 7 and 13 are coprime to 60.
        slot = index + len(SUBJECTS) if noise else index
        multiplier = 7 if repetition % 2 else 13
        ordinal = (multiplier * slot + 17 * (repetition - 1)) % 60
        return f"record_{ordinal:02d}{extension}"
    return f"{'noise' if noise else 'unit'}_{index:02d}{extension}"


def target_name(case, repetition, stage):
    return source_name(case, target_indices(case, repetition)[stage], repetition)


def corpus_digest(case, repetition, updated=False):
    """Canonical sequence is task slots then distractor slots, not filename order."""
    if case in CLICK_CASES:
        return CLICK_CASES[case]["target" if updated else "initial"]
    if case in REPAIR_CASES:
        return hashlib.sha256("".join(name + "\n" + body for name, body in repair_files(case, repetition, updated).items()).encode()).hexdigest()
    rows = []
    code = case.startswith("catalogue-code")
    targets = target_indices(case, repetition)
    for index, subject in enumerate(SUBJECTS):
        edition = 2 if updated and index == targets[update_index(case)] else 1
        value = ("field" if code and index == targets[1] else "V-") + hashlib.sha256(
            f"{ORACLE}:{case}:{index}:{edition}:{repetition}".encode()).hexdigest()[:12]
        body = (f"type {subject.capitalize()}Dispatch* = object\n  {value}*: string\n"
                if code and index == targets[1] else
                f'proc {subject}Dispatch*(): string =\n  result = "{value}"\n' if code else
                f"Dispatch register for {subject} clearance.\nApproved value: {value}\n"
                "The register applies to ordinary dispatch only.\n")
        rows.append(source_name(case, index, repetition) + "\n" + body)
    if case in PRESSURE_CASES + FAMILY_CASES:
        for index in range(PRESSURE_DECOYS):
            value = hashlib.sha256(f"{ORACLE}:{case}:noise:{index}:{repetition}".encode()).hexdigest()[:12]
            body = (f'proc warehouseInventory{index:02d}*(): string =\n  result = "N-{value}"\n'
                    if code else f"Warehouse inventory ledger {index:02d}.\nStock audit: N-{value}\n"
                    "Check storage bins and packing schedules.\n")
            rows.append(source_name(case, index, repetition, noise=True) + "\n" + body)
    return hashlib.sha256("".join(rows).encode()).hexdigest()

def repair_coefficients(index, repetition):
    return 2 + (index + repetition) % 7, 1 + (index * 3 + repetition) % 13, 30 + (index * 7 + repetition) % 41


def repair_body(case, index, repetition, updated=False):
    factor, offset, cap = repair_coefficients(index, repetition)
    if not updated and index in target_indices(case, repetition):
        factor += 1
        if case.endswith("-clamp"):
            cap += 3
        else:
            offset += 2
    expr = f"quantity * {factor} + {offset}"
    if case.endswith("-clamp"):
        expr = f"min({expr}, {cap})"
    return f"proc {SUBJECTS[index]}Dispatch*(quantity: int): int =\n  result = {expr}\n"


def repair_files(case, repetition, updated=False):
    if case in ALL_MULTILINGUAL_REPAIR_CASES:
        return multi.files(case,repetition,updated,source_name,target_indices,repair_coefficients)
    rows = {source_name(case, i, repetition): repair_body(case, i, repetition, updated)
            for i in range(len(SUBJECTS))}
    for i in range(PRESSURE_DECOYS):
        rows[source_name(case, i, repetition, noise=True)] = f"proc warehouseInventory{i:02d}*(): int =\n  result = {i}\n"
    rules = ["Dispatch policy (quantity is a nonnegative integer)."]
    for i, subject in enumerate(SUBJECTS):
        factor, offset, cap = repair_coefficients(i, repetition)
        rules.append(f"{subject}: multiply by {factor}, then add {offset}" +
                     (f", capped at {cap}." if case.endswith("-clamp") else "."))
    rows["policy.txt"] = "\n".join(rules) + "\n"
    if case in OBJECTIVE_REPAIR_CASES:
        # Public, immutable sample checks for every subject. No hidden oracle
        # input, target-specific hint or new native execution permission.
        checks = []
        for i, subject in enumerate(SUBJECTS):
            factor, offset, cap = repair_coefficients(i, repetition)
            expected = 3 * factor + offset
            if case.endswith("-clamp"):
                expected = min(expected, cap)
            checks.append(f"proc check{subject.capitalize()}Dispatch*(actual: int): bool =\n  result = actual == {expected}\n")
        rows["test_dispatch_contracts.nim"] = "".join(checks)
    return rows
