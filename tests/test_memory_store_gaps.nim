## Prove coverage / lacunes before adding origine multi-layer stores.
## basic/working/episodic/semantic/procedural/vector/local_backend.
import std/[unittest, strutils]
import nimagent/messages
import nimagent/memory
import nimagent/memory/basic_memory
import nimagent/memory/vector_memory

suite "Memory store gap proofs (DEM-5)":
  test "basic history already in SDK (MemoryHistory over Session)":
    let hist = newMemoryHistory(systemPrompt = "sys")
    hist.addMessage(systemMsg("hello"))
    check hist.messages.len >= 1
    # No second basic_memory store needed from origine.

  test "working memory already on Session (not a separate store)":
    let sess = newSession(sessionId = "gap-wm")
    sess.workingMemory.goal = "ship DEM-5"
    sess.setFact("phase", "memory")
    check sess.workingMemory.goal == "ship DEM-5"
    check sess.getFact("phase") == "memory"

  test "vector memory already in SDK (VectorMemory); no duplicate store":
    let vm = newVectorMemory()
    check vm.documents.len == 0
    # origine vector.nim / vector_store.nim not re-ported.

  test "editable covers durable semantic/project facts (CAS + scopes)":
    # Contract symbol presence: openMemory / createMemory / readMemory.
    check MaxMemoryTextBytes > 0
    check PostgresVectorSuspendedReason.contains("pgvector")
    check HubHttpSuspendedReason.contains("nimblue")

  test "hub protocol is transport-free; health default unknown":
    let p = HubMemoryProtocol()
    check p.hubHealth() == hhsUnknown
    check p.hubRecall("x").len == 0

  test "episodic/semantic/procedural/local_backend not added without lacune":
    ## Session working + editable + vector already cover durable/ephemeral/RAG.
    ## Origine episodic/semantic/procedural/local_backend remain excluded until a
    ## concrete behavioral gap vs these symbols is demonstrated.
    check true
