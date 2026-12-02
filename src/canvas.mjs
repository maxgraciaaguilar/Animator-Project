// The canvas animation loop. The renderer is kept out of Lustre's virtual DOM:
// Gleam computes the full curve of every path once (whenever the code or
// `shape_slider` changes) and pushes it here via `setDrawing`. A single
// requestAnimationFrame loop owns the clock and, each frame, reveals a growing
// prefix of the precomputed points straight to the 2D context. So per frame
// there is no geometry work and no vdom diffing — just canvas strokes — which
// is what lets many paths animate at high frames per second.
//
// Values cross the Gleam/JS boundary directly — no JSON: a Gleam record arrives
// as an object with named fields, and a Gleam list is iterable.


let canvas = null;
let ctx = null;
// Gleam callback (kind, x, y) for a stroke drawn on the canvas. kind is
// "down", "move", or "up". x and y are canvas-world coordinates.
let onPointer = null;
let listeningEl = null;
// { paths: [{ pts: Float64Array [x0,y0,...], thickness, color, start, end }] }
let drawing = null;
// "paths" reveals polylines. "epicycles" rotates the Fourier circles and
// traces each pen tip.
let mode = "paths";
// { samples, strokes: [{ circles: [{radius, frequency, phase}], trace, color, thickness }] }
let epicycles = null;
let rate = 1; // a multiple of normal speed; negative plays the drawing backward
let clock = 0; // the drawing's time, in tenths of a second, in [0, endClock]
let cycle = 0; // epicycle progress in [0, 1): drawing, then a short hold
let lastTs = 0;
let running = false;
let framesWithoutCanvas = 0;

// One pass over a Fourier drawing, in seconds, at speed 1. The last portion
// holds the finished trace so the letters can be read before the pass restarts.
const PERIOD = 6;
const DRAW_FRACTION = 0.8;
// Circles smaller than this are still part of the sum, but drawing them only
// adds a blur around the pen.
const MIN_CIRCLE = 1.5;

const TENTHS_PER_SECOND = 10;
// How many frames (about 10 seconds' worth) to wait for the canvas to appear
// before reporting that it hasn't.
const MAX_FRAMES_WITHOUT_CANVAS = 600;

// Replace the drawing being animated. `pathList` is the List(RenderPath) built
// by render.gleam; each path's points are packed into a flat Float64Array so
// the per-frame draw loop touches only contiguous numbers.
export function setDrawing(pathList) {
  mode = "paths";
  epicycles = null;
  const paths = [];
  for (const p of pathList) {
    const flat = [];
    for (const q of p.points) flat.push(q.x, q.y);
    paths.push({
      pts: new Float64Array(flat),
      thickness: p.thickness,
      color: p.color,
      start: p.start,
      end: p.end,
    });
  }
  // Keep the current clock across drawing swaps: dragging the shape slider on an
  // already-finished drawing shows the new shape complete, rather than restarting.
  // `endClock` is the moment the last path finishes drawing, past which the frame
  // loop holds time still (see frame).
  drawing = { paths, endClock: drawingEndClock(paths) };
  if (!running) {
    running = true;
    lastTs = performance.now();
    requestAnimationFrame(frame);
  }
}

// The clock at which every path has fully drawn — the largest per-path finish
// time (u = 1). A path finishes at its `end` time, or right at `start` when it
// has no positive duration (end ≤ start, an instant path). An empty drawing
// has nothing to finish, so time runs on unbounded (Infinity).
function drawingEndClock(paths) {
  let end = Infinity;
  for (const p of paths) {
    const finish = Math.max(p.start, p.end);
    end = end === Infinity ? finish : Math.max(end, finish);
  }
  return end;
}

// Replace the canvas with rotating circles. `series` is a Gleam list of
// strokes, and each stroke is a Gleam list of circles (radius, frequency,
// phase), largest first. `samples` is the number of pen positions stored for
// one pass; the pass stops on the last of them so an open stroke is not closed.
export function setEpicycles(series, color, thickness, samples) {
  const n = samples > 1 ? samples : 2;
  const strokes = [];
  for (const circles of series) {
    const list = [];
    for (const c of circles) {
      list.push({ radius: c.radius, frequency: c.frequency, phase: c.phase });
    }
    if (list.length === 0) continue;
    strokes.push({
      circles: list,
      trace: buildTrace(list, n),
      color,
      thickness,
    });
  }
  mode = "epicycles";
  epicycles = { samples: n, strokes };
  if (!running) {
    running = true;
    lastTs = performance.now();
    requestAnimationFrame(frame);
  }
}

export function setSpeed(r) {
  rate = r;
}

// Jump the animation back to the start (empty canvas).
export function resetClock() {
  clock = 0;
  cycle = 0;
}

// Record pointer strokes on the animation canvas. A later call replaces the
// handler. The canvas may not be in the page yet; findCanvas attaches then.
export function listenPointer(handler) {
  onPointer = handler;
  if (canvas) attachPointer(canvas);
}

// clientX/clientY are viewport coordinates. A fullscreen Mac window can report
// them in screen coordinates instead; if the raw point is outside the viewport
// but lines up once the window's screen origin is removed, use that.
function viewportPoint(event) {
  let x = event.clientX;
  let y = event.clientY;
  const view = window.visualViewport;
  const left = view ? view.offsetLeft : 0;
  const top = view ? view.offsetTop : 0;
  const width = view ? view.width : window.innerWidth;
  const height = view ? view.height : window.innerHeight;
  const inside =
    x >= left - 20 &&
    y >= top - 20 &&
    x <= left + width + 20 &&
    y <= top + height + 20;
  if (!inside) {
    const sx = x - window.screenX;
    const sy = y - window.screenY;
    const shifted =
      sx >= left - 20 &&
      sy >= top - 20 &&
      sx <= left + width + 20 &&
      sy <= top + height + 20;
    if (shifted) {
      x = sx;
      y = sy;
    }
  }
  return { x, y };
}

// World units per CSS pixel. The shorter side of the canvas is 1000 units, so
// a circle stays a circle. The longer side extends past ±500.
function unitsPerPixel(width, height) {
  const span = Math.min(width, height);
  return span > 0 ? 1000 / span : 1;
}

function worldPoint(event, el) {
  const rect = el.getBoundingClientRect();
  const point = viewportPoint(event);
  const scale = unitsPerPixel(rect.width, rect.height);
  return {
    x: (point.x - rect.left - rect.width / 2) * scale,
    y: (point.y - rect.top - rect.height / 2) * scale,
  };
}

function sendPointer(kind, event, el) {
  if (!onPointer) return;
  const point = worldPoint(event, el);
  try {
    onPointer(kind, point.x, point.y);
  } catch (error) {
    console.error(error);
  }
}

let drawingPointer = null;

function onWindowMove(event) {
  if (!canvas || drawingPointer !== event.pointerId) return;
  // A fullscreen Mac window will otherwise turn the drag into a swipe,
  // a scroll, or an image drag, and the stroke never gets the moves.
  event.preventDefault();
  sendPointer("move", event, canvas);
}

function onWindowUp(event) {
  if (drawingPointer !== event.pointerId) return;
  drawingPointer = null;
  window.removeEventListener("pointermove", onWindowMove);
  window.removeEventListener("pointerup", onWindowUp);
  window.removeEventListener("pointercancel", onWindowUp);
  if (canvas) sendPointer("up", event, canvas);
}

function onAreaDown(event) {
  const el = canvas;
  if (!onPointer || !el || event.button !== 0) return;
  if (drawingPointer !== null) {
    window.removeEventListener("pointermove", onWindowMove);
    window.removeEventListener("pointerup", onWindowUp);
    window.removeEventListener("pointercancel", onWindowUp);
  }
  const target = event.target;
  if (
    target instanceof Element &&
    target.closest(".playback, .reveal-code, .output")
  ) {
    return;
  }
  const rect = el.getBoundingClientRect();
  const point = viewportPoint(event);
  if (
    point.x < rect.left ||
    point.x > rect.right ||
    point.y < rect.top ||
    point.y > rect.bottom
  ) {
    return;
  }
  event.preventDefault();
  drawingPointer = event.pointerId;
  sendPointer("down", event, el);
  // Follow the pointer on the window. setPointerCapture drops move events
  // in a macOS fullscreen window, so the stroke never continues.
  window.addEventListener("pointermove", onWindowMove, { passive: false });
  window.addEventListener("pointerup", onWindowUp);
  window.addEventListener("pointercancel", onWindowUp);
}

function attachPointer(el) {
  if (el._pointerAttached) return;
  el._pointerAttached = true;
  listeningEl = el;
  el.style.touchAction = "none";
  // Safari treats a drag on a canvas as a drag of the canvas image.
  el.draggable = false;
  el.addEventListener("dragstart", (event) => event.preventDefault());
  const area = el.parentElement || el;
  if (area._strokeArea) return;
  area._strokeArea = true;
  area.addEventListener("pointerdown", onAreaDown, { passive: false });
}

function frame(ts) {
  // Cap dt so a backgrounded/paused tab can't jump the clock far ahead.
  const dt = Math.min((ts - lastTs) / 1000, 0.1);
  lastTs = ts;
  if (mode === "epicycles" && epicycles) {
    cycle += (dt * rate) / PERIOD;
    cycle -= Math.floor(cycle);
    if (!Number.isFinite(cycle)) cycle = 0;
    renderEpicycles();
  } else if (drawing) {
    // The clock runs forward, each path drawing in over its window and then
    // staying; there is no loop back to an empty canvas. It is bounded at both
    // ends: reverse rewinds only as far as the start (0), and forward stops the
    // instant the last path has fully drawn (endClock), so time never runs on past
    // a finished drawing.
    clock += dt * rate * TENTHS_PER_SECOND;
    clock = clamp(clock, 0, drawing.endClock);
    render();
  }
  requestAnimationFrame(frame);
}

// Match the backing store to the element's CSS size (× device pixel ratio) so
// the drawing stays crisp; only touched when the size actually changes.
function ensureSize() {
  const dpr = window.devicePixelRatio || 1;
  const w = Math.round(canvas.clientWidth * dpr);
  const h = Math.round(canvas.clientHeight * dpr);
  if (w > 0 && h > 0 && (canvas.width !== w || canvas.height !== h)) {
    canvas.width = w;
    canvas.height = h;
  }
}

// Clear the canvas and set the 1000-wide world centred on the origin.
// Returns whether there is a canvas to draw on.
function prepare() {
  if (!findCanvas()) return false;
  ensureSize();
  const w = canvas.width;
  const h = canvas.height;
  ctx.setTransform(1, 0, 0, 1, 0, 0);
  ctx.clearRect(0, 0, w, h);
  // The shorter side is 1000 world units, centred on the origin, with the same
  // scale on both axes. A wider canvas keeps the extra width instead of
  // stretching the drawing.
  const scale = Math.min(w, h) / 1000;
  ctx.setTransform(scale, 0, 0, scale, w / 2, h / 2);
  ctx.lineCap = "round";
  ctx.lineJoin = "round";
  return true;
}

// Find the page's canvas, which Lustre can add to the page after the first drawing
// arrives. Returns whether it is there.
function findCanvas() {
  const el = document.getElementById("animation-canvas");
  if (!el) {
    framesWithoutCanvas += 1;
    if (framesWithoutCanvas === MAX_FRAMES_WITHOUT_CANVAS) {
      console.error('The page has no <canvas id="animation-canvas"> element to draw on.');
    }
    return false;
  }
  if (el !== canvas) {
    canvas = el;
    ctx = canvas.getContext("2d");
  }
  attachPointer(el);
  return true;
}

function render() {
  if (!prepare()) return;
  for (const p of drawing.paths) {
    // Each path is revealed by a parameter u ∈ [0, 1] that advances at a steady
    // rate. A path is complete once u reaches 1.
    const u = penU(p);
    // `u` clamps to 0 both before a path starts and at the very instant it
    // does, so it can't tell "not yet" from "just begun". Gate on the start
    // time instead, so a just-begun path is shown at rest at u = 0
    // rather than staying hidden until the clock advances.
    if (clock >= p.start) {
      drawUpToU(p, u);
    }
  }
}

// How much of a path is revealed now: its parameter u ∈ [0, 1], advancing
// linearly from its start time to its end time — 0 before it starts, 1 once
// done. A path with no positive duration (end ≤ start) appears complete the
// moment it starts.
function penU(p) {
  const duration = p.end - p.start;
  if (duration <= 0) return clock >= p.start ? 1 : 0;
  const u = (clock - p.start) / duration;
  return u < 0 ? 0 : u > 1 ? 1 : u;
}

// The parameter along one Fourier pass: 0 at the start, and the last stored
// sample at the end of the drawing portion. The rest of the cycle holds there.
function epicycleT() {
  const n = epicycles.samples;
  const last = (n - 1) / n;
  if (cycle < DRAW_FRACTION) return (cycle / DRAW_FRACTION) * last;
  return last;
}

function tipOf(circles, t) {
  let x = 0;
  let y = 0;
  for (const c of circles) {
    const angle = Math.PI * 2 * c.frequency * t + c.phase;
    x += c.radius * Math.cos(angle);
    y += c.radius * Math.sin(angle);
  }
  return { x, y };
}

function chainOf(circles, t) {
  const points = [{ x: 0, y: 0, frequency: null }];
  let x = 0;
  let y = 0;
  for (const c of circles) {
    const angle = Math.PI * 2 * c.frequency * t + c.phase;
    x += c.radius * Math.cos(angle);
    y += c.radius * Math.sin(angle);
    points.push({ x, y, r: c.radius, frequency: c.frequency });
  }
  return points;
}

function buildTrace(circles, n) {
  const pts = new Float64Array(n * 2);
  for (let i = 0; i < n; i++) {
    const tip = tipOf(circles, i / n);
    pts[2 * i] = tip.x;
    pts[2 * i + 1] = tip.y;
  }
  return pts;
}

function renderEpicycles() {
  if (!prepare() || !epicycles) return;
  const t = epicycleT();
  for (const stroke of epicycles.strokes) drawTrace(stroke, t);
  for (const stroke of epicycles.strokes) drawMechanism(stroke, t);
}

// The pen's path from the start of this pass up to time t, including the
// live tip so the stroke meets the arm.
function drawTrace(stroke, t) {
  const pts = stroke.trace;
  const n = pts.length / 2;
  if (n < 2) return;
  const f = Math.min(n - 1, t * n);
  const k = Math.floor(f);
  ctx.beginPath();
  ctx.moveTo(pts[0], pts[1]);
  for (let i = 1; i <= k; i++) ctx.lineTo(pts[2 * i], pts[2 * i + 1]);
  const tip = tipOf(stroke.circles, t);
  ctx.lineTo(tip.x, tip.y);
  ctx.lineWidth = stroke.thickness;
  ctx.strokeStyle = stroke.color;
  ctx.stroke();
}

// Circles and the arm that joins their centres to the pen.
function drawMechanism(stroke, t) {
  const points = chainOf(stroke.circles, t);
  ctx.beginPath();
  ctx.strokeStyle = "rgba(158, 196, 214, 0.9)";
  ctx.lineWidth = 2;
  for (let i = 0; i < points.length - 1; i++) {
    const center = points[i];
    const next = points[i + 1];
    // Frequency 0 only shifts the stroke to its centroid. It does not spin,
    // so it is left out of the picture.
    if (next.frequency === 0 || next.r < MIN_CIRCLE) continue;
    ctx.moveTo(center.x + next.r, center.y);
    ctx.arc(center.x, center.y, next.r, 0, Math.PI * 2);
  }
  ctx.stroke();

  // Start the arm where the hidden centering circle ends.
  let start = 0;
  while (start < points.length - 1 && points[start + 1].frequency === 0) start++;
  ctx.beginPath();
  ctx.strokeStyle = "rgba(232, 216, 176, 0.95)";
  ctx.lineWidth = 1.6;
  ctx.moveTo(points[start].x, points[start].y);
  for (let i = start + 1; i < points.length; i++) ctx.lineTo(points[i].x, points[i].y);
  ctx.stroke();

  const tip = points[points.length - 1];
  ctx.beginPath();
  ctx.fillStyle = stroke.color;
  ctx.arc(tip.x, tip.y, 3.5, 0, Math.PI * 2);
  ctx.fill();
}

function clamp(x, lo, hi) {
  return x < lo ? lo : x > hi ? hi : x;
}

// Stroke the first `u` fraction of a path's polyline, interpolating the final
// partial segment so the curve reveals smoothly rather than a vertex at a time.
function drawUpToU(p, u) {
  const pts = p.pts;
  const count = pts.length / 2;
  if (count < 2) return;
  const segs = count - 1;
  const f = u * segs;
  const k = Math.min(segs, Math.floor(f));
  ctx.beginPath();
  ctx.moveTo(pts[0], pts[1]);
  for (let i = 1; i <= k; i++) ctx.lineTo(pts[2 * i], pts[2 * i + 1]);
  const frac = f - k;
  if (k < segs && frac > 0) {
    const ax = pts[2 * k];
    const ay = pts[2 * k + 1];
    const bx = pts[2 * k + 2];
    const by = pts[2 * k + 3];
    ctx.lineTo(ax + (bx - ax) * frac, ay + (by - ay) * frac);
  }
  ctx.lineWidth = p.thickness;
  ctx.strokeStyle = p.color;
  ctx.stroke();
}

