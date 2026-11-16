import nimagent
var enabled = true
llmTool("Invalid declaration", async = enabled):
  proc invalid(): int =
    return 42
