import nimagent
type Later = Future[int]
llmTool("Invalid sync Future alias", async = false):
  proc invalid(): Later =
    discard
