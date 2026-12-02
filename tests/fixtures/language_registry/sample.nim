proc greet*(name: string): string =
  ## Say hello.
  "hi " & name

proc run*() =
  discard greet("world")
