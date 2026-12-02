//// Plain strokes for the letters in "CS61A".
////
//// Coordinates are the canvas world: a 1000-wide box centred on the
//// origin, with +y downward. Every letter is the same height. Each stroke
//// is open: the 1 is a single stem, and nothing is drawn from the last
//// point back to the first.

import gleam/list
import shape.{type Path, type Point, Line, Path, Point}

/// The five letter strokes, in order: C, S, 6, 1, A.
pub fn cs61a() -> List(List(Point)) {
  [c, s, six, one, a]
}

/// Each stroke as line segments the canvas can draw. end <= start, so a
/// stroke appears all at once. The segments follow the points in order and
/// do not connect the end back to the start.
pub fn paths() -> List(Path) {
  paths_of(cs61a())
}

/// The same segments for any list of strokes, such as ones the pointer recorded.
pub fn paths_of(strokes: List(List(Point))) -> List(Path) {
  list.flat_map(strokes, stroke_paths)
}

fn stroke_paths(points: List(Point)) -> List(Path) {
  case points {
    [] | [_] -> []
    [start, ..rest] -> segments(start, rest)
  }
}

fn segments(start: Point, rest: List(Point)) -> List(Path) {
  case rest {
    [] -> []
    [next, ..more] -> [
      Path(shape: Line(start, next), start: 0.0, end: 0.0, thickness: 7.0),
      ..segments(next, more)
    ]
  }
}

const c: List(Point) = [
  Point(-164.0, -81.9),
  Point(-177.4, -89.8),
  Point(-191.9, -95.6),
  Point(-207.1, -99.0),
  Point(-222.6, -100.0),
  Point(-238.1, -98.6),
  Point(-253.2, -94.8),
  Point(-267.5, -88.7),
  Point(-280.7, -80.5),
  Point(-292.5, -70.3),
  Point(-302.6, -58.4),
  Point(-310.6, -45.1),
  Point(-316.5, -30.7),
  Point(-320.1, -15.5),
  Point(-321.4, -0.0),
  Point(-320.1, 15.5),
  Point(-316.5, 30.7),
  Point(-310.6, 45.1),
  Point(-302.6, 58.4),
  Point(-292.5, 70.3),
  Point(-280.7, 80.5),
  Point(-267.5, 88.7),
  Point(-253.2, 94.8),
  Point(-238.1, 98.6),
  Point(-222.6, 100.0),
  Point(-207.1, 99.0),
  Point(-191.9, 95.6),
  Point(-177.4, 89.8),
  Point(-164.0, 81.9),
]

const s: List(Point) = [
  Point(-136.0, 51.1),
  Point(-135.1, 60.6),
  Point(-132.3, 69.8),
  Point(-127.7, 78.3),
  Point(-121.7, 85.7),
  Point(-114.2, 91.8),
  Point(-105.8, 96.3),
  Point(-96.6, 99.1),
  Point(-87.1, 100.0),
  Point(-77.5, 99.1),
  Point(-68.3, 96.3),
  Point(-59.9, 91.8),
  Point(-52.5, 85.7),
  Point(-46.4, 78.3),
  Point(-41.8, 69.8),
  Point(-39.1, 60.6),
  Point(-38.1, 51.1),
  Point(-136.0, -51.1),
  Point(-135.1, -60.6),
  Point(-132.3, -69.8),
  Point(-127.7, -78.3),
  Point(-121.7, -85.7),
  Point(-114.2, -91.8),
  Point(-105.8, -96.3),
  Point(-96.6, -99.1),
  Point(-87.1, -100.0),
  Point(-77.5, -99.1),
  Point(-68.3, -96.3),
  Point(-59.9, -91.8),
  Point(-52.5, -85.7),
  Point(-46.4, -78.3),
  Point(-41.8, -69.8),
  Point(-39.1, -60.6),
  Point(-38.1, -51.1),
]

const six: List(Point) = [
  Point(100.5, -44.7),
  Point(99.5, -55.5),
  Point(96.3, -65.9),
  Point(91.2, -75.4),
  Point(84.3, -83.8),
  Point(75.9, -90.7),
  Point(66.4, -95.8),
  Point(56.0, -98.9),
  Point(45.2, -100.0),
  Point(34.4, -98.9),
  Point(24.0, -95.8),
  Point(14.5, -90.7),
  Point(6.1, -83.8),
  Point(-0.8, -75.4),
  Point(-5.9, -65.9),
  Point(-9.1, -55.5),
  Point(-10.1, -44.7),
  Point(-10.1, 44.7),
  Point(-9.1, 55.5),
  Point(-5.9, 65.9),
  Point(-0.8, 75.4),
  Point(6.1, 83.8),
  Point(14.5, 90.7),
  Point(24.0, 95.8),
  Point(34.4, 98.9),
  Point(45.2, 100.0),
  Point(56.0, 98.9),
  Point(66.4, 95.8),
  Point(75.9, 90.7),
  Point(84.3, 83.8),
  Point(91.2, 75.4),
  Point(96.3, 65.9),
  Point(99.5, 55.5),
  Point(100.5, 44.7),
  Point(99.5, 33.9),
  Point(96.3, 23.5),
  Point(91.2, 13.9),
  Point(84.3, 5.6),
  Point(75.9, -1.3),
  Point(66.4, -6.4),
  Point(56.0, -9.6),
  Point(45.2, -10.6),
  Point(34.4, -9.6),
  Point(24.0, -6.4),
  Point(14.5, -1.3),
  Point(6.1, 5.6),
  Point(-0.8, 13.9),
  Point(-5.9, 23.5),
  Point(-9.1, 33.9),
  Point(-10.1, 44.7),
]

const one: List(Point) = [
  Point(142.5, -100.0),
  Point(142.5, 100.0),
]

const a: List(Point) = [
  Point(184.5, 100.0),
  Point(252.9, -100.0),
  Point(321.4, 100.0),
  Point(291.5, 19.3),
  Point(214.3, 19.3),
]
