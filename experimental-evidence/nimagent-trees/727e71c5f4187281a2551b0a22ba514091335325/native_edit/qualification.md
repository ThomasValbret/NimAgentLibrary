# Experimental Linux file publication for workEdit

The host can select the experimental writer for any edit strategy. The agent sees the existing logical tool and its active schema.

```nim
import nimagent
import nimagent/worktools

let agent = newAgent(offline = true)
var limits = defaultWorkToolLimits()
limits.nativeEdit = true
agent.bindWorkTools(repo, @["src/module.nim"], limits = limits)
```

The default uses Git. The option changes the single final file publication inside the existing lock, after the SDK checks authority, revision, patch scope, applicability and initial tree fingerprint and records its intent. The SDK then checks the actual resulting tree, issues the usual completion artifact and includes the writer's logical I/O counters in `nativeIO`.

## Implementation and limits

The writer borrows up to three byte spans from the validated before and after strings. It finds the longest common prefix and suffix and writes the intervening replacement by byte offset. Multiple hunks coalesce into the middle span. The fixed array of three iovecs bounds bookkeeping. The upstream Hashline formatter already indexes line starts by offset. The writer requires no additional line index or per-line allocation. All formats currently construct the full validated postimage for the common proof. That cost is included in the measurements.

Linux opens path components relative to directory descriptors, rejects symlinks and checks the entire source against the expected bytes. A random, exclusively created sibling receives the vectors. Short writes advance through the remaining spans; EINTR retries the syscall. The writer verifies length and compares the entire staged result against the validated postimage through a read-only private mapping. Only the staged file is mapped. It restores the permission bits, synchronizes and closes the staging file, rechecks the source identity and metadata, and renames the file over the destination. The directory is then synchronized and the final file is opened and checked byte for byte. Existing readers keep the previous inode.

The supported target is a singly linked, regular file with ordinary mode bits in a private workspace on a local Linux filesystem. Additional attributes, including ACLs, or a staging ownership mismatch cause refusal. The common workspace mandate can impose narrower restrictions. The option refuses on other operating systems. The writer relies on exclusive access by cooperating workspace writers. Processes sharing the host account and independently mutating the directory are outside this guarantee. File replacement has atomic visibility. Durability requires successful file and directory synchronization and storage honoring those requests. An error acknowledging rename, an interruption after intent or failed post-publication checks needs reconciliation. An abrupt kill can leave a sibling staging file for inspection. A subsequent workspace snapshot detects untracked files.

## Qualification

Tested source `73a9ab60e69f6e22e06082a2460669623147948a`, tree `0fc2a35112f568e0e2ead9f92cd117e0b8195cbc`, clean before and after qualification. Host Linux 6.8.0-147-generic x86_64, ext4, AMD EPYC 9355P, Nim 2.4.0 ORC, Git 2.43.0, Python 3.12.3. This run used the host toolchain. The integrated Docker qualification is a separate receipt.

| Status | Step | Exit |
| --- | --- | ---: |
| PASS | Compile and run test_native_edit, including injected short write, EINTR, ENOSPC and post-rename sync failure | 0 |
| PASS | Compile release benchmark with allocation statistics | 0 |
| PASS | Run all 24 independent read/edit/byte-oracle trials | 0 |
| PASS | git diff --check and git status --short | 0 |

The unit suite also checks empty inputs and outputs, Unicode and CRLF, modes, open-reader visibility, stale input, file limits, symlinks, hard links, rejected paths and cleanup. The post-rename fault leaves the new bytes present with an indeterminate outcome. The failed staging write preserves the old bytes. No provider is configured for these measurements.

```sh
nim c -r --path:src --out:/tmp/native-unit tests/test_native_edit.nim
nim c -d:release -d:nimAllocStats --path:src --out:/tmp/native-bench tests/bench_native_edit.nim
python3 scripts/qa/native_edit_bench.py /tmp/native-bench > measurements.jsonl
git diff --check
git status --short
```

The initial Git commit is shared within each fixture's trials. Every measurement starts a fresh process in an independent local clone. Both variants dispatch workRead and an Exact workEdit with minimal feedback, then verify the entire file using an independent expected string. The timer includes the two dispatches and this byte oracle. Setup, Git clone and an additional standalone post-edit snapshot are outside that timer. Three repeats alternate which backend runs first. Sources use fixed-width lines and one unique target.

| File bytes | Line bytes | Writer | Elapsed ms | CPU ms incl. children | Nim allocations | Peak image KiB | Standalone snapshot ms |
| ---: | ---: | --- | ---: | ---: | ---: | ---: | ---: |
| 4096 | 16 | Git | 76.52 | 44.12 | 9791 | 9444 | 17.95 |
| 4096 | 16 | Native | 74.98 | 40.95 | 9611 | 9544 | 17.27 |
| 65536 | 64 | Git | 85.38 | 40.40 | 16736 | 10660 | 17.91 |
| 65536 | 64 | Native | 84.82 | 44.93 | 16556 | 10748 | 17.48 |
| 65536 | 1024 | Git | 90.53 | 52.71 | 8036 | 10712 | 17.89 |
| 65536 | 1024 | Native | 88.06 | 51.25 | 7856 | 10808 | 18.12 |
| 262144 | 64 | Git | 129.17 | 66.39 | 44384 | 14928 | 20.95 |
| 262144 | 64 | Native | 116.93 | 66.71 | 44204 | 14980 | 20.46 |

Values are medians. Linux process I/O character and storage byte deltas include measurement overhead and waited-for Git children. Cached reads can record zero physical read bytes. The additional snapshot measures the cost of a single checksum/checkout verification on the resulting state. Nim allocations count ORC allocation calls during dispatch and oracle only. VmHWM measures the process image lifetime including fixture input and setup; children are reported separately in the raw rows. The mapping consumes page cache and resident pages. Native writer counters count source, mapped stage and final readback bytes. Git writer-only counters are unavailable and stored as null.

On these fixtures the native arm used one writev call per proposal, had slightly higher median image peaks, and lower median elapsed time. The two 64-KiB fixtures exhibit different allocation counts despite identical file sizes. Three repetitions on one shared machine do not establish a general speedup, application-level memory saving or any effect on model behavior. The writer remains experimental.

The [raw measurements](measurements.jsonl) have SHA-256 `9505372a31d038ccdc642e1fc316632874dfa6966ee0c8a6740755dde24da57a`. Tested binary SHA-256 `b2bab933c2f8b562a7e0f3738de984b6e10d364e763091a48488a95496fcbdb4`. Raw unit and benchmark compile log SHA-256 values are `6fe7982b0e5c4ed3e63edb60bc68615cbc99448b1b5a1d30ee934e52322ea25a` and `a7a7eb7939d3f5d4b71a176ca2c1f59d806c893f366eb917f9c043d8f81d1491`. The benchmark emitted an empty stderr log.
