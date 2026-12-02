//// Animator -- an application for program-generated drawings.

import builtins
import data
import drawing
import editor
import errors
import examples
import fourier
import gleam/float
import gleam/int
import gleam/list
import gleam/result
import gleam/string
import lustre
import lustre/attribute as attr
import lustre/effect.{type Effect}
import lustre/element.{type Element}
import lustre/element/html
import lustre/event
import outlines
import parser
import render
import shape.{type Path, type Point, Point}

/// Your app's public address, once you've deployed it in Problem 13, such as
/// "https://your-username.github.io/animator/".
pub const public_url = "https://maxgraciaaguilar.github.io/Animator-Project/"

/// Set to True if you would like your app's URL included in the course gallery.
pub const include_app_in_gallery = False

/// A link to your video from Problem 14, which anyone with the link can watch.
pub const video_url =
  "https://drive.google.com/file/d/1f8DLLY7iD--RVe0DKZ62VUHDAR5Lmx3k/view?usp=sharing"

/// Set to True if you would like your video included in the course gallery.
pub const include_video_in_gallery = False

const default_code =
  "fn draw(shape_slider: Int) -> List(Path) {\n  [Path(Line(Point(0, 0), Point(100, 100)), 0, 10, 2)]\n}\n"

// Stroke colour for every path. Draw functions don't choose a colour.
const stroke_color = "#e8d8b0"

// shape_slider is an Int in this range. The canvas starts at normal speed, 1.
const shape_min = 0

const shape_max = 100

const speed_min = -2.0

const speed_max = 2.0

// Option value for "create a drawing". Not a name a drawing can have.
const new_drawing = "\u{0}"

// ── Model ──────────────────────────────────────────────────────────────────────

pub type Model {
  Model(
    // The code in the editor.
    source: String,
    // Whether the code editor is shown.
    code_open: Bool,
    output: String,
    // Value passed to draw as shape_slider, in [0, 100].
    shape_slider: Int,
    // Shape slider while a Fourier drawing is showing, in [0, 1000].
    // The circle count is logarithmic in this position.
    fourier_slider: Int,
    // Animation speed as a multiple of normal. Negative plays backward.
    speed: Float,
    // Named drawings. Starts as examples.all; new ones are added at the end.
    drawings: List(#(String, String)),
    // Name of the drawing open in the editor.
    current: String,
    // True while the canvas is showing pointer strokes instead of CS61A.
    freehand: Bool,
    // Finished pointer strokes, in the order they were drawn.
    strokes: List(List(Point)),
    // The stroke under the pointer, newest point first. Empty when the pointer is up.
    active: List(Point),
    // Fourier circles for each stroke on the canvas. Empty while a draw
    // function owns the canvas. Computed once per stroke, then filtered by
    // the shape slider.
    series: List(List(fourier.Circle)),
  )
}

pub type Msg {
  SetCode(String)
  SetShapeSlider(String)
  SetSpeed(String)
  SelectDrawing(String)

  // Layout controls
  ToggleCode
  // Draw the hardcoded "CS61A" outlines on the canvas.
  ShowOutlines
  // Erase whatever is on the canvas.
  Clear
  // A freehand stroke on the canvas, in canvas-world coordinates.
  StrokeDown(Float, Float)
  StrokeMove(Float, Float)
  StrokeUp
}

// ── Init ───────────────────────────────────────────────────────────────────────

pub fn init(_flags: Nil) -> #(Model, Effect(Msg)) {
  let #(drawings, name) = case data.load_library() {
    Ok(data.Library(current, drawings)) -> #(drawings, current)
    Error(_) -> examples_library()
  }
  let source = case list.find(drawings, fn(drawing) { drawing.0 == name }) {
    Ok(#(_, source)) -> source
    Error(_) -> default_code
  }
  #(
    Model(
      source:,
      code_open: True,
      output: "",
      shape_slider: 0,
      fourier_slider: fourier.slider_max,
      speed: 1.0,
      drawings:,
      current: name,
      freehand: False,
      strokes: [],
      active: [],
      series: [],
    ),
    // Effects that happen automatically at the start go here.
    // The source is already loaded, so SetCode does not replace the outlines.
    effect.batch([
      editor.mount(source, SetCode),
      effect.from(fn(dispatch) { dispatch(SetCode(source)) }),
      effect.from(fn(dispatch) { dispatch(ShowOutlines) }),
      effect.from(fn(dispatch) {
        render.listen_pointer(fn(kind, x, y) {
          dispatch(case kind {
            "down" -> StrokeDown(x, y)
            "move" -> StrokeMove(x, y)
            _ -> StrokeUp
          })
        })
      }),
    ]),
  )
}

// Parse and evaluate a draw function at the given shape-slider value, returning
// the rendered paths on success, or a human-readable message on failure.
fn run_source(shape_slider: Int, source: String) -> Result(List(Path), String) {
  case parser.parse_program(source, builtins.global_frame()) {
    Error(msg) -> Error(msg)
    Ok(program) ->
      drawing.try_draw(shape_slider, program)
      // Convert Error(EvalError) to Error(String) with a useful error message.
      |> result.map_error(errors.error_message)
  }
}

// ── Update ─────────────────────────────────────────────────────────────────────

pub fn update(model: Model, msg: Msg) -> #(Model, Effect(Msg)) {
  case msg {
    ToggleCode -> #(Model(..model, code_open: !model.code_open), effect.none())

    // After each keystroke in the editor, evaluate user code and report errors.
    SetCode(text) ->
      case run_source(model.shape_slider, text) {
        // Parsed and evaluated: animate the paths from the start. The canvas
        // clock stops when the last path finishes, and a new drawing keeps
        // that time unless it is rewound.
        Ok(paths) -> {
          case text == model.source {
            True -> #(remember_source(model, text, ""), effect.none())
            False -> #(
              remember_source(leave_freehand(model), text, ""),
              show_drawing(paths, True),
            )
          }
        }
        // Broken (parse or evaluation): show the code's error and draw nothing.
        Error(message) -> #(
          remember_source(leave_freehand(model), text, message),
          show_drawing([], True),
        )
      }

    SelectDrawing(value) ->
      case value == new_drawing {
        False -> open_drawing(model, value)
        // An empty name means the prompt was cancelled or left blank.
        True ->
          case string.trim(data.prompt_drawing_name()) {
            "" -> #(model, effect.none())
            name ->
              case
                list.find(model.drawings, fn(drawing) { drawing.0 == name })
              {
                Ok(_) -> open_drawing(model, name)
                Error(_) -> {
                  let drawings =
                    list.append(model.drawings, [#(name, default_code)])
                  open_drawing(Model(..model, drawings:), name)
                }
              }
          }
      }

    // A new shape replaces the drawing but keeps the clock, so a finished
    // animation stays finished instead of replaying on every drag.
    SetShapeSlider(raw) ->
      case int.parse(raw) {
        Error(_) -> #(model, effect.none())
        Ok(value) ->
          case fourier_mode(model) {
            // The circles are already computed. The slider only chooses how
            // many to keep, on a log scale from 0 to 1000. A stroke still
            // under the pointer stays as it was drawn until the pointer goes up.
            True -> {
              let value = int.clamp(value, 0, fourier.slider_max)
              case model.series, model.active {
                series, [] if series != [] -> #(
                  Model(..model, fourier_slider: value),
                  show_epicycles(series, value, False),
                )
                _, _ -> #(Model(..model, fourier_slider: value), effect.none())
              }
            }
            False -> {
              let value = int.clamp(value, shape_min, shape_max)
              case run_source(value, model.source) {
                Ok(paths) -> {
                  case value == model.shape_slider {
                    True -> #(model, effect.none())
                    False -> #(
                      Model(
                        ..leave_freehand(model),
                        shape_slider: value,
                        output: "",
                      ),
                      show_drawing(paths, False),
                    )
                  }
                }
                Error(message) -> #(
                  Model(
                    ..leave_freehand(model),
                    shape_slider: value,
                    output: message,
                  ),
                  show_drawing([], False),
                )
              }
            }
          }
      }

    // The browser reports a range input's whole-number stops as "2" and "-2",
    // which float.parse rejects, so the ends of the slider never changed speed.
    ShowOutlines -> {
      let series = list.map(outlines.cs61a(), fourier.coefficients)
      #(
        Model(..leave_freehand(model), strokes: [], active: [], series:),
        show_epicycles(series, model.fourier_slider, True),
      )
    }

    Clear -> #(
      Model(..leave_freehand(model), strokes: [], active: [], series: []),
      show_drawing([], False),
    )

    StrokeDown(x, y) -> #(Model(..model, active: [Point(x, y)]), effect.none())

    StrokeMove(x, y) ->
      case model.active {
        [] -> #(model, effect.none())
        [last, ..] -> {
          let point = Point(x, y)
          case far_enough(last, point) {
            False -> #(model, effect.none())
            True -> {
              let active = [point, ..model.active]
              // The first real movement replaces whatever was on the canvas.
              // Later drags add another curve and do not join it to the earlier ones.
              let strokes = case model.freehand {
                True -> model.strokes
                False -> []
              }
              #(
                Model(
                  ..model,
                  freehand: True,
                  strokes:,
                  active:,
                  series: case model.freehand {
                    True -> model.series
                    False -> []
                  },
                ),
                show_drawing(
                  outlines.paths_of(
                    list.append(strokes, [list.reverse(active)]),
                  ),
                  False,
                ),
              )
            }
          }
        }
      }

    StrokeUp ->
      case list.length(model.active) >= 2 {
        False -> #(Model(..model, active: []), effect.none())
        True -> {
          let strokes = list.append(model.strokes, [list.reverse(model.active)])
          let series = list.map(strokes, fourier.coefficients)
          #(
            Model(..model, freehand: True, strokes:, active: [], series:),
            show_epicycles(series, model.fourier_slider, True),
          )
        }
      }

    SetSpeed(raw) ->
      case parse_rate(raw) {
        Error(_) -> #(model, effect.none())
        Ok(rate) -> {
          let rate = float.clamp(rate, speed_min, speed_max)
          #(
            Model(..model, speed: rate),
            effect.from(fn(_) { render.set_speed(rate) }),
          )
        }
      }
  }
}

// Drop the in-progress stroke and stop treating the canvas as freehand, so the
// next drag starts a new set of curves. Finished strokes are cleared by the caller
// when the letters come back.
fn leave_freehand(model: Model) -> Model {
  Model(..model, freehand: False, active: [], series: [])
}

// Skip pointer samples that barely moved, so a stroke stays a modest list of points.
fn far_enough(a: Point, b: Point) -> Bool {
  let dx = b.x -. a.x
  let dy = b.y -. a.y
  dx *. dx +. dy *. dy >. 4.0
}

// A slider value, including a whole number such as "-2" or "2".
fn parse_rate(raw: String) -> Result(Float, Nil) {
  case float.parse(raw) {
    Ok(rate) -> Ok(rate)
    Error(_) -> result.map(int.parse(raw), int.to_float)
  }
}

// The drawings a browser with nothing saved starts from.
fn examples_library() -> #(List(#(String, String)), String) {
  let drawings = case examples.all {
    [] -> [#("drawing", default_code)]
    all -> all
  }
  let name = case drawings {
    [#(name, _), ..] -> name
    [] -> "drawing"
  }
  #(drawings, name)
}

// Keep the open drawing's latest source in the library and in localStorage.
fn remember_source(model: Model, text: String, output: String) -> Model {
  let model =
    Model(
      ..model,
      source: text,
      output:,
      drawings: list.map(model.drawings, fn(drawing) {
        case drawing.0 == model.current {
          True -> #(model.current, text)
          False -> drawing
        }
      }),
    )
  data.save_library(data.Library(
    current: model.current,
    drawings: model.drawings,
  ))
  model
}

// Show one named drawing in the editor and play it from the start.
fn open_drawing(model: Model, name: String) -> #(Model, Effect(Msg)) {
  case list.find(model.drawings, fn(drawing) { drawing.0 == name }) {
    Error(_) -> #(model, effect.none())
    Ok(#(_, source)) -> {
      let model = Model(..model, current: name)
      data.save_library(data.Library(current: name, drawings: model.drawings))
      #(
        model,
        effect.batch([
          editor.mount(source, SetCode),
          effect.from(fn(dispatch) { dispatch(SetCode(source)) }),
        ]),
      )
    }
  }
}

// Letters and pointer strokes use the log slider. A draw function does not.
fn fourier_mode(model: Model) -> Bool {
  model.freehand || model.series != []
}

// Send paths to the canvas. rewind starts the clock over; leaving it keeps the
// current time, which is what a shape-slider drag should do.
fn show_drawing(paths: List(Path), rewind: Bool) -> Effect(Msg) {
  effect.from(fn(_) {
    render.set_drawing(render_paths(paths))
    case rewind {
      True -> render.reset_clock()
      False -> Nil
    }
  })
}

// Rotate the stored circles. rewind starts the pass over; a slider drag keeps
// the current time and only changes how many circles are in the sum.
fn show_epicycles(
  series: List(List(fourier.Circle)),
  slider: Int,
  rewind: Bool,
) -> Effect(Msg) {
  let kept =
    list.map(series, fn(circles) {
      fourier.keep(circles, fourier.circle_count(slider))
    })
  effect.from(fn(_) {
    render.set_epicycles(kept, stroke_color, 7.0, fourier.samples)
    case rewind {
      True -> render.reset_clock()
      False -> Nil
    }
  })
}

// ── View ──────────────────────────────────────────────────────────────────
//
// Two side-by-side panes: the code editor on the left and its rendered output on
// the right. The code column can be hidden to expand the right pane.

pub fn view(model: Model) -> Element(Msg) {
  let app_class = case model.code_open {
    True -> "app"
    False -> "app code-hidden"
  }
  // The code column still exists even when hidden (CSS collapses it) so the
  // mounted CodeMirror editor keeps its state across show/hide.
  html.div([attr.class(app_class)], [
    html.div([attr.class("code-col")], [
      editor.view_panel(ToggleCode),
    ]),
    view_anim(model),
  ])
}

// Turn evaluated paths into the polylines the canvas animates.
fn render_paths(paths: List(Path)) -> List(render.RenderPath) {
  list.map(paths, fn(path) { render.render_path(path, stroke_color) })
}

fn view_anim(model: Model) -> Element(Msg) {
  html.div([attr.class("canvas-area")], [
    view_reveal_code(model),
    html.canvas([attr.id("animation-canvas"), attr.class("canvas")]),
    view_output(model),
    view_playback(model),
  ])
}

fn view_playback(model: Model) -> Element(Msg) {
  html.div([attr.class("playback")], [
    html.div([attr.class("playback-actions")], [
      html.button(
        [
          attr.class("icon-btn"),
          attr.type_("button"),
          event.on_click(ShowOutlines),
        ],
        [html.text("Show CS61A")],
      ),
      html.button(
        [
          attr.class("icon-btn"),
          attr.type_("button"),
          event.on_click(Clear),
        ],
        [html.text("Clear")],
      ),
    ]),
    view_drawing_select(model),
    case fourier_mode(model) {
      True ->
        slider_row(
          "Shape",
          int.to_string(fourier.circle_count(model.fourier_slider)),
          int.to_string(model.fourier_slider),
          "0",
          int.to_string(fourier.slider_max),
          "1",
          "shape-slider",
          SetShapeSlider,
        )
      False ->
        slider_row(
          "Shape",
          int.to_string(model.shape_slider),
          int.to_string(model.shape_slider),
          int.to_string(shape_min),
          int.to_string(shape_max),
          "1",
          "shape-slider",
          SetShapeSlider,
        )
    },
    slider_row(
      "Speed",
      float.to_string(model.speed),
      float.to_string(model.speed),
      float.to_string(speed_min),
      float.to_string(speed_max),
      "0.1",
      "speed-slider",
      SetSpeed,
    ),
  ])
}

fn view_drawing_select(model: Model) -> Element(Msg) {
  let saved =
    list.map(model.drawings, fn(drawing) {
      html.option(
        [attr.value(drawing.0), attr.selected(drawing.0 == model.current)],
        drawing.0,
      )
    })
  html.label([attr.class("playback-row")], [
    html.span([attr.class("playback-label")], [html.text("Drawing")]),
    html.select(
      [
        attr.class("drawing-select"),
        attr.value(model.current),
        attr.attribute("data-test-id", "drawing-select"),
        event.on_change(SelectDrawing),
      ],
      list.append(saved, [
        html.option([attr.value(new_drawing)], "New drawing…"),
      ]),
    ),
  ])
}

fn slider_row(
  label: String,
  readout: String,
  value: String,
  min: String,
  max: String,
  step: String,
  test_id: String,
  on_input: fn(String) -> Msg,
) -> Element(Msg) {
  html.label([attr.class("playback-row")], [
    html.span([attr.class("playback-label")], [html.text(label)]),
    html.input([
      attr.type_("range"),
      attr.min(min),
      attr.max(max),
      attr.step(step),
      attr.value(value),
      attr.attribute("data-test-id", test_id),
      event.on_input(on_input),
      event.on_change(on_input),
    ]),
    html.span([attr.class("playback-value")], [html.text(readout)]),
  ])
}

// A parse or evaluation error, drawn over the canvas. Nothing is shown while
// the current source evaluates.
fn view_output(model: Model) -> Element(Msg) {
  case model.output {
    "" -> element.none()
    text -> html.pre([attr.class("output")], [html.text(text)])
  }
}

// The button that brings the code column back, overlaid on the top-left of the
// right pane. Nothing is rendered while the column is already showing (its own
// header holds the button that hides it).
fn view_reveal_code(model: Model) -> Element(Msg) {
  case model.code_open {
    True -> element.none()
    False ->
      html.button(
        [
          attr.class("icon-btn reveal-code"),
          attr.attribute("title", "Show code"),
          event.on_click(ToggleCode),
        ],
        [html.text("⟩")],
      )
  }
}

// ── Main ───────────────────────────────────────────────────────────────────────

pub fn main() -> Nil {
  let app = lustre.application(init, update, view)
  let assert Ok(_) = lustre.start(app, "#app", Nil)
  Nil
}
