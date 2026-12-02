//// Discrete Fourier coefficients of a stroke.
////
//// A stroke is sampled at even steps along its length. Each sample is a
//// complex number, x + iy, in canvas coordinates. The transform produces one
//// circle per frequency: its radius, its integer frequency (negative
//// frequencies spin the other way), and its starting phase. Circles are
//// ordered largest radius first, which puts the offset of the stroke first
//// and the detail after it.

import gleam/float
import gleam/int
import gleam/list
import gleam/result
import outlines
import shape.{type Path, type Point, Point}

/// Samples taken along a stroke, and the number of circles a full series has.
pub const samples = 128

/// The shape slider runs from 0 to this while a Fourier drawing is showing.
/// The circle count is logarithmic in that position: 0 keeps one rotating
/// circle and the top keeps every rotating circle. The frequency-0 circle
/// that centers the stroke is always included and is not counted here.
pub const slider_max = 1000

const pi = 3.141592653589793

/// One epicycle. `frequency` is how many turns it makes while the stroke is
/// traced once. `phase` is its starting angle, in radians.
pub type Circle {
  Circle(radius: Float, frequency: Int, phase: Float)
}

@external(javascript, "./fourier_ffi.mjs", "cos")
fn cos(x: Float) -> Float

@external(javascript, "./fourier_ffi.mjs", "sin")
fn sin(x: Float) -> Float

@external(javascript, "./fourier_ffi.mjs", "atan2")
fn atan2(y: Float, x: Float) -> Float

/// Coefficients of one stroke, largest radius first.
pub fn coefficients(points: List(Point)) -> List(Circle) {
  let sampled = sample(points, samples)
  let count = list.length(sampled)
  case count < 2 {
    True -> []
    False ->
      frequencies(count)
      |> list.map(fn(frequency) { coefficient(sampled, count, frequency) })
      |> list.sort(fn(a, b) { float.compare(b.radius, a.radius) })
  }
}

/// How many rotating circles a Fourier slider position keeps.
/// Position 0 keeps one. Position `slider_max` keeps every rotating circle.
/// Equal steps on the slider multiply the count by the same ratio.
pub fn circle_count(slider: Int) -> Int {
  let rotating = samples - 1
  case slider <= 0 {
    True -> 1
    False ->
      case slider >= slider_max {
        True -> rotating
        False -> {
          let t = int.to_float(slider) /. int.to_float(slider_max)
          let log_n =
            float.logarithm(int.to_float(rotating)) |> result.unwrap(0.0)
          let count = float.round(float.exponential(log_n *. t))
          int.clamp(count, 1, rotating)
        }
      }
  }
}

/// The centering circle (frequency 0) plus the `count` largest rotating
/// circles. The centering circle comes first. Zero keeps every circle.
pub fn keep(circles: List(Circle), count: Int) -> List(Circle) {
  let #(center, rotating) =
    list.partition(circles, fn(circle) { circle.frequency == 0 })
  let rotating = case count <= 0 {
    True -> rotating
    False -> list.take(rotating, count)
  }
  list.append(center, rotating)
}

/// The curve drawn by `circles` over one period, without the jump back to the
/// first sample. With every coefficient this passes through the samples.
pub fn trace(circles: List(Circle), steps: Int) -> List(Point) {
  case circles, steps < 2 {
    [], _ | _, True -> []
    _, False ->
      range(0, steps - 1)
      |> list.map(fn(step) {
        let t = int.to_float(step) /. int.to_float(steps)
        let #(x, y) =
          list.fold(circles, #(0.0, 0.0), fn(at, circle) {
            let angle =
              2.0 *. pi *. int.to_float(circle.frequency) *. t +. circle.phase
            #(
              at.0 +. circle.radius *. cos(angle),
              at.1 +. circle.radius *. sin(angle),
            )
          })
        Point(x, y)
      })
  }
}

/// One polyline per curve, using the largest `count` circles of each.
/// Zero keeps them all.
pub fn paths(series: List(List(Circle)), count: Int) -> List(Path) {
  list.map(series, fn(circles) { trace(keep(circles, count), samples) })
  |> outlines.paths_of
}

// ── Sampling ──────────────────────────────────────────────────────────────────

type Seg {
  Seg(ax: Float, ay: Float, bx: Float, by: Float, length: Float)
}

fn sample(points: List(Point), count: Int) -> List(#(Float, Float)) {
  let segs = segments(points)
  let total = list.fold(segs, 0.0, fn(sum, seg) { sum +. seg.length })
  case total <=. 0.0 || count < 2 {
    True -> list.map(points, fn(point) { #(point.x, point.y) })
    False ->
      range(0, count - 1)
      |> list.map(fn(step) {
        point_at(segs, total *. int.to_float(step) /. int.to_float(count))
      })
  }
}

fn segments(points: List(Point)) -> List(Seg) {
  case points {
    [a, b, ..rest] -> {
      let dx = b.x -. a.x
      let dy = b.y -. a.y
      let length = float.square_root(dx *. dx +. dy *. dy) |> result.unwrap(0.0)
      [Seg(a.x, a.y, b.x, b.y, length), ..segments([b, ..rest])]
    }
    _ -> []
  }
}

fn point_at(segs: List(Seg), dist: Float) -> #(Float, Float) {
  case segs {
    [] -> #(0.0, 0.0)
    [seg] -> interpolate(seg, dist)
    [seg, ..rest] ->
      case dist <=. seg.length {
        True -> interpolate(seg, dist)
        False -> point_at(rest, dist -. seg.length)
      }
  }
}

fn interpolate(seg: Seg, dist: Float) -> #(Float, Float) {
  let t = case seg.length <=. 0.0 {
    True -> 0.0
    False -> dist /. seg.length
  }
  #(seg.ax +. { seg.bx -. seg.ax } *. t, seg.ay +. { seg.by -. seg.ay } *. t)
}

// ── The transform ─────────────────────────────────────────────────────────────

fn frequencies(count: Int) -> List(Int) {
  range(0, count - 1)
  |> list.map(fn(k) {
    case k <= count / 2 {
      True -> k
      False -> k - count
    }
  })
}

fn coefficient(
  samples: List(#(Float, Float)),
  count: Int,
  frequency: Int,
) -> Circle {
  let #(re, im) =
    list.index_fold(samples, #(0.0, 0.0), fn(acc, sample, k) {
      let #(x, y) = sample
      let #(re, im) = acc
      let theta =
        2.0
        *. pi
        *. int.to_float(frequency)
        *. int.to_float(k)
        /. int.to_float(count)
      let c = cos(theta)
      let s = sin(theta)
      // (x + iy) * (cos θ - i sin θ)
      #(re +. x *. c +. y *. s, im +. y *. c -. x *. s)
    })
  let scale = int.to_float(count)
  let re = re /. scale
  let im = im /. scale
  let radius = float.square_root(re *. re +. im *. im) |> result.unwrap(0.0)
  Circle(radius:, frequency:, phase: atan2(im, re))
}

fn range(from: Int, to: Int) -> List(Int) {
  case from > to {
    True -> []
    False -> [from, ..range(from + 1, to)]
  }
}
