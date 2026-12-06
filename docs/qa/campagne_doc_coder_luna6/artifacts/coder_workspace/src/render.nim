import std/strutils
import ./[types, game]

proc draw*(state: GameState) =
  stdout.write("\e[2J\e[H")
  echo "Snake  Score: ", state.score, "   (WASD or arrows, Q quits)"
  echo "+", repeat('-', BoardWidth), "+"
  for y in 0..<BoardHeight:
    var line = "|"
    for x in 0..<BoardWidth:
      let p = Point(x: x, y: y)
      var cell = ' '
      if p == state.food: cell = '*'
      for i, part in state.snake:
        if p == part: cell = (if i == 0: '@' else: 'o')
      line.add(cell)
    echo line, "|"
  echo "+", repeat('-', BoardWidth), "+"
