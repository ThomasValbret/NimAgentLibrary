import nimagent

type InnerFuture = Future[int]

llmTool("Nested Future through an alias", async = true):
  proc nestedAlias(): Future[InnerFuture] {.async.} =
    let pending = newFuture[int]("inner")
    pending.complete(42)
    return pending

let registry = newToolRegistry([nestedAliasTool()])
echo waitFor registry.invokeToolRaw("nestedAlias", "{}")
