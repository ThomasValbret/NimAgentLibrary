"""Aggregate four local replay arms without exporting messages, paths or arguments."""
import argparse
from collections import Counter
from hashlib import sha256
import json
import stat
import subprocess
from pathlib import Path


def rows(path):
    with path.open() as source:
        yield from (json.loads(line) for line in source)


def digest(path):
    return sha256(path.read_bytes()).hexdigest()


def journal_index(root):
    index = {}
    for path in root.glob("trial-*/storage/*/records.jsonl"):
        goal = None
        diagnoses = Counter()
        prompts, estimates, hints, starts = [], [], [], 0
        for record in rows(path):
            event = record["payload"]
            if record["kind"] == "srkJournalEvent":
                attrs = event["attributes"]
                if event["kind"] == "jekRunStarted" and attrs.get("goalId"):
                    goal = attrs["goalId"]
                if event["kind"] == "jekPolicyDecision" and attrs.get("observedAction"):
                    diagnoses[attrs.get("code", attrs.get("observation", "unknown"))] += 1
                if event["kind"] == "jekInferenceStarted":
                    prompts.append(attrs["messageContentBytes"])
                    estimates.append(attrs["estimatedPromptTokens"])
                    starts += 1
            elif record["kind"] == "srkEntry":
                message = event["message"]
                # One host objective per fresh run. Later User entries are the actual
                # messages appended by the correction hook, including in v1.
                if message["role"] == "User" and starts:
                    hints.append((starts, message["content"].encode()))
        assert goal and goal not in index
        index[goal] = prompts, estimates, hints, diagnoses, path.parents[2] / "workspace"
    return index


def skipped_refusals(history, consumed):
    # Match receipt order as call IDs are only unique within a provider turn.
    observations = iter(history["observations"])
    seen = set()
    repeated, other = 0, 0
    for turn, reply in enumerate(history["turns"]):
        for ident, tool, arg_digest in reply["calls"]:
            obs = next(observations, None)
            if obs is None:
                continue  # No dispatched result in this recording.
            assert obs[:2] == [ident, tool], (history["session"], ident)
            code = obs[2]
            if tool != "workEdit":
                continue
            signature = (arg_digest, code)
            if code == "ok":
                seen.clear()
                continue
            if turn >= consumed:
                if signature in seen:
                    repeated += 1
                else:
                    other += 1
            seen.add(signature)
    return repeated, other


def summarize(root, mode, history, baseline):
    folder = root / mode
    journal = journal_index(folder)
    counters = Counter()
    reasons, boundaries, diagnoses = Counter(), Counter(), Counter()
    vectors, lost, gained, focus = {}, [], [], {}
    for trial in rows(folder / "replay.jsonl"):
        ident = trial["trial"]
        assert ident not in vectors and ident in history and trial["realPosts"] == 0
        h = history[ident]
        verified = trial["verified"]
        code = trial["execution"]["runCode"]
        if h["verified"] and not verified:
            lost.append(ident)
        if verified and not h["verified"]:
            gained.append(ident)
        reasons[code or "completed"] += 1
        if trial.get("replayBoundary"):
            boundaries[trial["replayBoundary"]] += 1
        messages, tokens, hints, observed, workspace = journal.pop(trial["execution"]["goalId"])
        diagnoses.update(observed)
        # Inspect the checkout independently of replay/reporter verdicts.
        def git(*args):
            return subprocess.check_output(["git", "-C", str(workspace), *args], text=True).strip()
        assert git("rev-parse", "HEAD") == h["base"]
        assert {p.name for p in workspace.iterdir()} == {".git", "settings.ini"}
        target = workspace / "settings.ini"
        assert stat.S_ISREG(target.lstat().st_mode)
        assert not git("diff", "HEAD", "--summary")  # mode/type changes
        assert (digest(target) == h["finalSha256"]) == trial["finalMatchesHistory"]
        counters["workspaceScopeAndModeChecked"] += 1
        counters["verifiedWithSuspendedRun"] += verified and trial["execution"]["runStatus"] == "rsSuspended"
        assert trial["estimatedPromptTokens"] == tokens
        vectors[ident] = messages, tokens
        counters["preservedHistoricalExact"] += verified and h["verified"]
        counters["exactFinalFiles"] += verified
        counters["sameFinalBytesAsHistory"] += trial["finalMatchesHistory"]
        counters["responsesConsumed"] += trial["turns"]
        counters["fixtureInferenceAttempts"] += len(messages)
        counters["requestedEdits"] += trial["edits"]
        counters["estimatedPromptTokens"] += sum(tokens)
        counters["messageContentBytes"] += sum(messages)
        counters["schemaBytes"] += sum(trial["schemaBytes"])
        counters["hintEntries"] += len(hints)
        counters["hintBytesAppended"] += sum(len(msg) for _, msg in hints)
        counters["duplicateHintsWithinTrial"] += len(hints) - len({msg for _, msg in hints})
        counters["hintsWithoutLaterRecordedReply"] += sum(at >= trial["turns"] for at, _ in hints)
        counters["unknownModelReactionTrialsWithHint"] += bool(hints)
        counters["hintsWithLaterRecordedReply"] += sum(at < trial["turns"] for at, _ in hints)
        unconsumed, different = skipped_refusals(h,trial["turns"])
        counters["unconsumedRepeatedHistoricalEditRefusals"] += unconsumed
        counters["unconsumedOtherHistoricalEditRefusals"] += different
        if baseline:
            # Matched request positions only, excluding requests invented by a reminder.
            old_bytes, old_tokens = baseline[ident]
            counters["matchedRequestPositions"] += min(len(old_bytes),len(messages))
            counters["matchedMessageBytesDeltaVsP0"] += sum(a-b for a,b in zip(messages,old_bytes))
            counters["matchedEstimateDeltaVsP0"] += sum(a-b for a,b in zip(tokens,old_tokens))
        if ident in ["trial-3RhXKtyZ","trial-RbF6KbHY"]:
            focus[ident] = dict(consumed=trial["turns"], edits=trial["edits"], exact=verified,
                                runCode=code, hints=len(hints), journalSha256=h["journalSha256"])
    assert len(history) == len(vectors) == 120 and not journal
    elapsed, user, system, rss, exitcode = (root / (mode + ".time")).read_text().split()
    assert int(exitcode) == 0
    return dict(trials=len(vectors), metrics=dict(counters), lost=sorted(lost), gained=sorted(gained),
                replayBoundaries=dict(boundaries), runCodes=dict(reasons), toolDiagnoses=dict(sorted(diagnoses.items())), winningTraces=focus,
                worker=dict(wallSeconds=float(elapsed), userSeconds=float(user),
                            systemSeconds=float(system), peakRssKiB=int(rss),exit=int(exitcode)),
                replaySha256=digest(folder / "replay.jsonl"), modelReportedTokens=None,
                modelReaction=None, providerPosts=0), vectors


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root",type=Path)
    parser.add_argument("candidate_sha")
    parser.add_argument("output",type=Path)
    args = parser.parse_args()
    path = args.root / "audit.jsonl"
    history = {r["session"]:r for r in rows(path)}
    result = dict(sourceSha=args.candidate_sha, baselineSha="08f656205e0fa1ca74b8e6a425714bc3b9806dd0",
                  auditSha256=digest(path), reporterSha256=digest(Path(__file__)), arms={})
    baseline = None
    for mode in ("P0","P1","P2","P3"):
        result["arms"][mode], vectors = summarize(args.root,mode,history,baseline)
        if mode == "P0":
            baseline = vectors
    args.output.write_text(json.dumps(result,indent=2) + "\n")


if __name__ == "__main__":
    main()
