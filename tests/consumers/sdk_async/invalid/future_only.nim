import nimagent
llmTool("Invalid declaration", async = true):
  proc invalid(): Future[int] =
    return nil
