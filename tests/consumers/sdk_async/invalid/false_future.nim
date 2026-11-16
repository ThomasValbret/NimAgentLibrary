import nimagent
llmTool("Invalid declaration", async = false):
  proc invalid(): Future[int] {.async.} =
    return 42
