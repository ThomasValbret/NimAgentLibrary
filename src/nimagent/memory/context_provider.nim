## Pluggable memory fact provider for context assembly.
## Adapted from origine context_provider; hosts implement retrieveFacts.
type
  MemoryFact* = object
    label*: string
    category*: string
    content*: string
    score*: float

  MemoryContextProvider* = ref object of RootObj

method retrieveFacts*(provider: MemoryContextProvider, query: string,
                      topK: int = 3): seq[MemoryFact] {.base.} =
  ## Default: no facts. Concrete providers override.
  discard
  @[]
