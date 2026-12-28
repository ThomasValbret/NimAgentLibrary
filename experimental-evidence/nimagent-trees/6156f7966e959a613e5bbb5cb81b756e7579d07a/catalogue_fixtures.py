"""Frozen synthetic catalogue oracles; never call a model or read a workspace.

The Nim worker independently implements this generator. Original case IDs and
canonical digests remain stable. Varied cases rotate both subject targets and
source filenames; a subject family remains in a single held-out fold.
"""
import hashlib

ORACLE = "catalogue-navigation/1"
CASES = ("catalogue-code", "catalogue-documents")
PRESSURE_CASES = tuple(case + "-pressure" for case in CASES)
VARIED_CASES = tuple(case + "-varied" for case in CASES)
ALL_CASES = CASES + PRESSURE_CASES + VARIED_CASES
PRESSURE_DECOYS = 48
SUBJECTS = ("amber", "birch", "cobalt", "dune", "elm", "frost",
            "garnet", "harbor", "iris", "juniper", "kite", "linden")


def repetition_family(case, repetition):
    """Same target subjects / type layout stay together in validation."""
    return (repetition - 1) % len(SUBJECTS) if case in VARIED_CASES else None


def target_indices(case, repetition):
    shift = 5 * repetition_family(case, repetition) if case in VARIED_CASES else 0
    return tuple((i + shift) % len(SUBJECTS) for i in (7, 2, 7))


def source_name(case, index, repetition, *, noise=False):
    extension = ".nim" if case.startswith("catalogue-code") else ".txt"
    if case in VARIED_CASES:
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
    rows = []
    code = case.startswith("catalogue-code")
    targets = target_indices(case, repetition)
    for index, subject in enumerate(SUBJECTS):
        edition = 2 if updated and index == targets[2] else 1
        value = ("field" if code and index == targets[1] else "V-") + hashlib.sha256(
            f"{ORACLE}:{case}:{index}:{edition}:{repetition}".encode()).hexdigest()[:12]
        body = (f"type {subject.capitalize()}Dispatch* = object\n  {value}*: string\n"
                if code and index == targets[1] else
                f'proc {subject}Dispatch*(): string =\n  result = "{value}"\n' if code else
                f"Dispatch register for {subject} clearance.\nApproved value: {value}\n"
                "The register applies to ordinary dispatch only.\n")
        rows.append(source_name(case, index, repetition) + "\n" + body)
    if case in PRESSURE_CASES + VARIED_CASES:
        for index in range(PRESSURE_DECOYS):
            value = hashlib.sha256(f"{ORACLE}:{case}:noise:{index}:{repetition}".encode()).hexdigest()[:12]
            body = (f'proc warehouseInventory{index:02d}*(): string =\n  result = "N-{value}"\n'
                    if code else f"Warehouse inventory ledger {index:02d}.\nStock audit: N-{value}\n"
                    "Check storage bins and packing schedules.\n")
            rows.append(source_name(case, index, repetition, noise=True) + "\n" + body)
    return hashlib.sha256("".join(rows).encode()).hexdigest()
