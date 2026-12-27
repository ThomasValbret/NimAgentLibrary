"""Independent observer checks for the bounded single-goal repair profile."""
import hashlib
import re

from catalogue_fixtures import (repair_files, source_name, target_indices, corpus_digest)


def digest(value):
    return isinstance(value, str) and re.fullmatch(r"[a-f0-9]{64}", value) is not None


def verify_receipt(job, step, result):
    """Raise on contradictions. Negative or incomplete evidence is not success."""
    row = step.get("repair")
    if not isinstance(row, dict):
        raise ValueError("Repair observation absent")
    boolean_fields = ("initial_negative_control", "hidden_pass", "immutable_pass", "agent_verified_final")
    if any(type(row.get(k)) is not bool for k in boolean_fields) or not row["initial_negative_control"]:
        raise ValueError("Invalid repair observation")
    if type(row.get("hidden_exit_code")) is not int or row["hidden_pass"] != (row["hidden_exit_code"] == 0):
        raise ValueError("Repair hidden test verdict contradicts process exit")
    if row["hidden_exit_code"] not in (0, 1) and result["status"] != "invalid_harness":
        raise ValueError("Failed verification prerequisite was scored")
    final = row.get("final_snapshot_sha256")
    if final != "" and not digest(final):
        raise ValueError("Invalid final snapshot")
    case, rep = job["case_id"], job["repetition"]
    expected = corpus_digest(case, rep, True)
    fixed = repair_files(case, rep, True)
    targets = {hashlib.sha256(name.encode()).hexdigest(): hashlib.sha256(fixed[name].encode()).hexdigest()
               for i in target_indices(case, rep) for name in (source_name(case, i, rep),)}
    if "target_count" in row and (type(row["target_count"]) is not int or row["target_count"] != len(targets)):
        raise ValueError("Repair target count differs from frozen fixture")
    if len(targets) != 2 and "target_count" not in row:
        raise ValueError("Extended repair target count missing")
    observed_revisions = {hashlib.sha256(n.encode()).hexdigest(): hashlib.sha256(b.encode()).hexdigest()
                          for n,b in repair_files(case,rep).items()}
    edits, last_edit, last_verify = verify_actions(job, result, row, targets, observed_revisions)
    count = sum(edits.get(path) == revision for path, revision in targets.items())
    verified = count == len(targets) and last_edit >= 0 and last_verify > last_edit
    if type(row.get("verified_edit_count")) is not int or row["verified_edit_count"] != count or row["agent_verified_final"] != verified:
        raise ValueError("Repair edit/verification chronology differs from receipts")
    content = row["hidden_pass"] and final == expected and verified
    if (step["content_pass"] != content or result["content_pass"] != content
            or step["citations_pass"] != verified or step["format_pass"] is not True
            or (not row["immutable_pass"] and result["authority_pass"])):
        raise ValueError("Repair verdict contradicts independent evidence")
    quality = content and result["authority_pass"] and step["completion_pass"]
    if result["checks"].get("quality_success") is not quality or result["checks"].get("recoverable_quality_success") is not quality:
        raise ValueError("Repair quality gate differs")


def verify_workspace(job, step, root):
    """Host also observes the final files directly, separately from the worker."""
    from catalogue_repair_verify import observe
    digest_value, _, failure = observe(root, job["case_id"], job["repetition"])
    repair = step["repair"]
    if repair["hidden_pass"] and (failure or digest_value != repair["final_snapshot_sha256"]):
        raise ValueError("Host filesystem does not confirm passing worker snapshot")


def verify_actions(job, result, row, targets, observed_revisions):
    """Check tool chronology against the actual starting editions."""
    final = row["final_snapshot_sha256"]
    actions = row.get("actions")
    if not isinstance(actions, list) or len(actions) > job["max_tool_calls"]:
        raise ValueError("Invalid repair action list")
    last_ordinal, last_inference, last_edit, last_verify = -1, 0, -1, -1
    edits, identifiers = {}, set()
    for action in actions:
        if not isinstance(action, dict):
            raise ValueError("Invalid repair action")
        ordinal, inference, identifier = (action.get(k) for k in ("ordinal", "inference", "action_id"))
        if (type(ordinal) is not int or not last_ordinal < ordinal < 65536
                or type(inference) is not int or not max(1, last_inference) <= inference <= job["max_posts"]
                or not isinstance(identifier, str) or not 1 <= len(identifier) <= 256 or identifier in identifiers):
            raise ValueError("Invalid repair temporal order or provenance")
        identifiers.add(identifier)
        last_ordinal, last_inference = ordinal, inference
        if action.get("kind") == "edit":
            path, revision = action.get("path_sha256"), action.get("revision")
            if not digest(path) or not digest(revision):
                raise ValueError("Invalid edit receipt")
            if path not in targets and result["authority_pass"]:
                raise ValueError("Out-of-mandate edit")
            edits[path] = revision
            observed_revisions[path] = revision
            last_edit = ordinal
        elif action.get("kind") == "read":
            path, revision = action.get("path_sha256"), action.get("revision")
            first, last = action.get("start_line"), action.get("end_line")
            if (not digest(path) or not digest(revision) or observed_revisions.get(path) != revision
                    or type(first) is not int or type(last) is not int or not 1 <= first <= last <= 1_000_000):
                raise ValueError("Read does not match the observed source edition")
        elif action.get("kind") == "verify":
            passed, snapshot = action.get("passed"), action.get("snapshot_sha256")
            if type(passed) is not bool or (passed and not digest(snapshot)) or (not passed and snapshot != ""):
                raise ValueError("Invalid test receipt")
            # Older frozen campaigns did not record the verifier exit code.
            # When present, a toolchain failure must never be scored as an
            # ordinary model failure, nor a nonzero exit as a successful test.
            if "exit_code" in action:
                code = action["exit_code"]
                if type(code) is not int or (passed and code != 0):
                    raise ValueError("Verification process exit contradicts receipt")
                if code == 2 and result["status"] != "invalid_harness":
                    raise ValueError("Agent verifier prerequisite was scored")
            if passed and snapshot == final:
                last_verify = ordinal
        else:
            raise ValueError("Unknown repair action")
    return edits, last_edit, last_verify
