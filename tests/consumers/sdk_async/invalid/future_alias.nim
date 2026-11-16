import nimagent
type Later = Future[int]
llmTool("Invalid Future alias", async = true):
  proc invalid(): Later =
    discard
