"""Reconstruct accepted trials from private SDK journals. Export structural evidence only."""
import argparse
import csv
import hashlib
import json
from collections import Counter
from pathlib import Path
from difflib import SequenceMatcher

from ten_edits import fixtures


def digest(data):
    return hashlib.sha256(data).hexdigest()


def decode(text):
    try:
        obj = json.loads(text)
        return obj if isinstance(obj, dict) else {}
    except ValueError:
        return {}


def reconstruct(row, path, before, expected):
    arm = path.parents[2]
    report_path = arm.parent / (row["strategy"] + ".json")
    if digest(report_path.read_bytes()) != row["reportSha256"]:
        raise ValueError(f"Report mismatch for {arm.name}")
    report = json.loads(report_path.read_bytes())
    actual = (arm / "workspace/settings.ini").read_bytes()
    if (actual == expected) != report["verified"] or report["session"] != row["session"]:
        raise ValueError(f"Oracle or session mismatch for {arm.name}")
    turns, observations, events, tags = [], [], Counter(), set()
    dispatch, seen = {}, set()
    prompts, manifest_ids = [], []
    inferences, reads_writes, verification = [], [], []
    settings_path = arm.parent.parent / "settings.json"
    settings = json.loads(settings_path.read_bytes())
    for line in path.read_bytes().splitlines():
        record = json.loads(line)
        p = record["payload"]
        if record["kind"] == "srkContextManifest":
            manifest_ids.append(p["manifestId"])
        if record["kind"] == "srkWorkingMemory" and p["systemPrompt"]:
            hashed = digest(p["systemPrompt"].encode())
            if hashed not in prompts:
                prompts.append(hashed)
        if record["kind"] == "srkJournalEvent":
            kind, a = p["kind"], p["attributes"]
            events[kind] += 1
            if kind in ("jekToolCompleted", "jekToolDenied", "jekToolFailed"):
                dispatch[a["toolCallId"]] = [kind, p["eventId"], a.get("errorKind")]
            if kind in ("jekInferenceStarted", "jekInferenceCompleted", "jekInferenceFailed"):
                inferences.append(dict(event=p["eventId"], action=p["actionId"], kind=kind,
                    durationMs=p["durationMs"], manifest=p["manifestId"],
                    attributes={k:a[k] for k in ("model","provider","estimatedPromptTokens",
                        "messageContentBytes","schemaBytes","providerSend","finishReason") if k in a}))
            if kind == "jekStepVerified":
                verification.append(dict(event=p["eventId"],passed=a.get("passed"),tree=a.get("tree")))
            if kind == "jekInferenceFailed":
                if "timed out" in p["message"].lower():
                    tags.add("timeout")
                if "Campaign budget refused" in p["message"]:
                    tags.add("accounting_refusal")
            if kind == "jekInferenceCompleted" and a.get("finishReason") in ("length","max_tokens"):
                tags.add("output_truncated")
        if record["kind"] != "srkEntry":
            continue
        m = p["message"]
        content = m.get("content", "")
        if m["role"] == "Assistant":
            calls = []
            for c in m["toolCalls"]:
                args = c["arguments"]
                key = digest(json.dumps(decode(args), sort_keys=True).encode()) if decode(args) else digest(args.encode())
                calls.append([c["id"], c["name"], key])
            turns.append(dict(message=p["messageId"], textBytes=len(content.encode()),
                              textCallShape=bool(decode(content).get("name") and "arguments" in decode(content)),
                              calls=calls))
        elif m["role"] == "Tool":
            obj = decode(content)
            code = obj.get("code") or obj.get("status") or "unstructured"
            tool = m["toolName"]
            observations.append([m["toolCallId"],tool,code])
            if tool in ("workRead","workEdit"):
                reads_writes.append(dict(call=m["toolCallId"],resultDigest=digest(content.encode()),
                    revision=obj.get("revision"),previousRevision=obj.get("previousRevision"),
                    applied=obj.get("applied")))
            if tool == "workEdit":
                if code == "ok":
                    seen.clear()
                else:
                    proposal = next((c[2] for t in reversed(turns) for c in t["calls"] if c[0] == m["toolCallId"]), None)
                    if proposal and (code, proposal) in seen:
                        tags.add("repeated_failure")
                    seen.add((code, proposal))
                    if code in ("invalid_anchor","stale_revision"):
                        tags.add(code)
                    elif code == "patch_unapplicable":
                        tags.add("patch_unapplicable")
                    elif code != "unstructured" and row["strategy"] == "Patch":
                        tags.add("invalid_patch")
            if code == "command_not_approved":
                tags.add("mandate_denied")
        elif m["role"] == "User":
            prompts.append(digest(content.encode()))
    for _, _, err in dispatch.values():
        if err == "ekValidation":
            tags.add("invalid_arguments")
    if turns and not any(t["calls"] for t in turns):
        tags.add("no_tool_call")
    if report["verified"]:
        tags.add("verified_but_run_suspended" if row["runStatus"] == "rsSuspended" else "verified_success")
    elif row["runStatus"] == "rsCompleted" and turns and not turns[-1]["calls"]:
        tags.add("premature_final_answer")
    if not report["verified"] and any(o[1:] == ["workEdit","ok"] for o in observations):
        tags.add("edit_applied_wrong_result")
        def changes(new):
            old = before.splitlines(keepends=True)
            new = new.splitlines(keepends=True)
            return {(i,j,tuple(new[k:l])) for op,i,j,k,l in
                    SequenceMatcher(None,old,new,autojunk=False).get_opcodes() if op != "equal"}
        if set() < changes(actual) < changes(expected):
            tags.add("incomplete_edit")
    if row["code"] in ("max_steps_reached", "provider_budget_exhausted", "tool_budget_exhausted"):
        tags.add("budget_exhausted")
    if events["jekInferenceFailed"]:
        tags.add("provider_error")
    return dict(session=arm.name, model=row["model"], task=row["task"], strategy=row["strategy"],
                reportSha256=row["reportSha256"], journalSha256=digest(path.read_bytes()),
                finalSha256=digest(actual), base=report["base"], provider=report["provider"],
                settingsSha256=digest(settings_path.read_bytes()), controllerSettings={
                    k:settings[k] for k in ("model","maxCompletionTokens","localThreads","modelContextTokens")
                    if k in settings}, actualWireBody=None, inferences=inferences,
                fileResults=reads_writes, verifier=verification,
                initialEntries=report["initialHistoryEntries"], promptHashes=prompts,
                schemaBytes=report["schemaBytesByInference"], manifests=manifest_ids,
                turns=turns, dispatch=dispatch, observations=observations, events=events,
                posts=report["providerPosts"], seconds=float(row["seconds"]), run=row["runStatus"],
                code=row["code"], verified=report["verified"], tags=sorted(tags))


def audit(root, index):
    cases = {name: (before, after) for name, before, after, _ in fixtures()}
    paths = {p.parents[2].name:p for p in root.glob("*/*/trial-*/storage/*/records.jsonl")}
    with index.open() as f:
        for row in csv.DictReader(f):
            yield reconstruct(row, paths[row["session"]], *cases[row["task"]])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("--index", type=Path, default=Path("docs/qa/ten-editions-models.csv"))
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--matrix", type=Path)
    args = parser.parse_args()
    rows = list(audit(args.root, args.index))
    if len({r["session"] for r in rows}) != 120:
        raise ValueError("Incomplete historical campaign")
    args.output.write_text("".join(json.dumps(r, separators=(",",":"))+"\n" for r in rows))

    if args.matrix:
        columns = "session model task strategy reportSha256 journalSha256 finalSha256 posts seconds".split()
        with args.matrix.open("w", newline="") as stream:
            writer = csv.writer(stream, lineterminator="\n")
            writer.writerow(columns + ["firstReply","observations","tags","verified"])
            for row in rows:
                turns = row["turns"]
                first = "unavailable"
                if turns:
                    first = "calls" if turns[0]["calls"] else "call-shaped-text" if turns[0]["textCallShape"] else "text"
                writer.writerow([row[k] for k in columns] + [first,
                    " ".join(tool+"/"+code for _,tool,code in row["observations"]),
                    " ".join(row["tags"]),row["verified"]])
