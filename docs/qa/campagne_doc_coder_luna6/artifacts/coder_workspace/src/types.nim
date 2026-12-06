type
  Point* = object
    x*: int
    y*: int

  Direction* = enum
    up, down, left, right

  GameState* = object
    snake*: seq[Point]
    food*: Point
    direction*: Direction
    score*: int
    over*: bool

proc `==`*(a, b: Point): bool = a.x == b.x and a.y == b.y
