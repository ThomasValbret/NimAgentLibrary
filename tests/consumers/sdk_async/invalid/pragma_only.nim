import nimagent
llmTool("Invalid declaration", async = true):
  proc invalid(): int {.async.} =
    return 42
