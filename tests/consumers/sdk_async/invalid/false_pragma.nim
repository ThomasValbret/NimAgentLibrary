import nimagent
llmTool("Invalid declaration", async = false):
  proc invalid(): int {.async.} =
    return 42
