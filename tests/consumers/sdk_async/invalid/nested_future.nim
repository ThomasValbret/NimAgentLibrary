import nimagent
llmTool("Invalid declaration", async = true):
  proc invalid(): Future[Future[int]] {.async.} =
    discard
