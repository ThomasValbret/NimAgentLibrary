import std/random
import ./types

const
  BoardWidth* = 30
  BoardHeight* = 16

proc inside(p: Point): bool = p.x >= 0 and p.x < BoardWidth and p.y >= 0 and p.y < BoardHeight
proc occupies(s: seq[Point], p: Point): bool =
  for part in s:
    if part == p: return true
  false

proc spawnFood*(snake: seq[Point]): Point =
  var free: seq[Point] = @[]
  for y in 0..<BoardHeight:
    for x in 0..<BoardWidth:
      let p = Point(x: x, y: y)
      if not occupies(snake, p): free.add(p)
  if free.len == 0: return Point(x: 0, y: 0)
  free[rand(free.high)]

proc newGame*(): GameState =
  randomize()
  let center = Point(x: BoardWidth div 2, y: BoardHeight div 2)
  result.snake = @[center, Point(x: center.x - 1, y: center.y), Point(x: center.x - 2, y: center.y)]
  result.direction = Direction.right
  result.food = spawnFood(result.snake)

proc opposite(a, b: Direction): bool =
  (a == up and b == down) or (a == down and b == up) or
  (a == left and b == right) or (a == right and b == left)

proc step*(state: var GameState) =
  if state.over: return
  let head = state.snake[0]
  var next = head
  case state.direction
  of up: dec next.y
  of down: inc next.y
  of left: dec next.x
  of right: inc next.x
  if not inside(next) or occupies(state.snake, next):
    state.over = true
    return
  state.snake.insert(next, 0)
  if next == state.food:
    inc state.score
    state.food = spawnFood(state.snake)
  else:
    discard state.snake.pop()

proc turn*(state: var GameState, direction: Direction) =
  if not opposite(state.direction, direction): state.direction = direction
