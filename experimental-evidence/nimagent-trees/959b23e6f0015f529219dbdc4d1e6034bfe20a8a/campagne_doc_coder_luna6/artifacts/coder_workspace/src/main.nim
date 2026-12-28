import std/[terminal, os]
import ./[game, render, scores, types]

proc keyDirection(ch: char, current: Direction): Direction =
  case ch.toLowerAscii
  of 'w': up
  of 's': down
  of 'a': left
  of 'd': right
  else: current

proc main() =
  var state = newGame()
  enableRawMode()
  defer: disableRawMode()
  while not state.over:
    draw(state)
    if kbhit():
      let ch = getch()
      if ch == 'q' or ch == 'Q': return
      state.turn(keyDirection(ch, state.direction))
    sleep(120)
    state.step()
  draw(state)
  saveScore(state.score)
  echo "Game over! Score: ", state.score
  echo "Best scores: ", highScores().join(", ")

when isMainModule:
  main()
