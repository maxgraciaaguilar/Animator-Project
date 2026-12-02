//// The library of saved drawings. A drawing is a name and the source of its draw
//// function.
////
//// The whole library is one localStorage string. Each drawing's source is stored
//// unchanged, so text typed into the editor appears in that string as typed.

import gleam/int
import gleam/list
import gleam/result
import gleam/string

/// Every saved drawing, plus the name of the one that was open.
pub type Library {
  Library(current: String, drawings: List(#(String, String)))
}

const library_key = "animator-drawings"

// ── localStorage (data_ffi.mjs) ───────────────────────────────────────────────

/// The string stored in localStorage under key, or an Error if there isn't one.
@external(javascript, "./data_ffi.mjs", "storageGet")
pub fn storage_get(key: String) -> Result(String, Nil)

/// Store value in localStorage under key, replacing anything already there. If that
/// isn't possible, this logs the reason to the browser console.
@external(javascript, "./data_ffi.mjs", "storageSet")
pub fn storage_set(key: String, value: String) -> Nil

// ── The new-drawing prompt (data_ffi.mjs) ─────────────────────────────────────

/// Prompt the user to name a new drawing; "" (empty string) means they
/// cancelled or left it blank.
@external(javascript, "./data_ffi.mjs", "promptDrawingName")
pub fn prompt_drawing_name() -> String

// ── The saved library ─────────────────────────────────────────────────────────

/// The library last saved in this browser, or Error if there is nothing saved
/// or the saved text can't be read.
pub fn load_library() -> Result(Library, Nil) {
  use raw <- result.try(storage_get(library_key))
  use #(count, rest) <- result.try(read_int_line(raw))
  use #(current, rest) <- result.try(read_chunk(rest))
  use #(drawings, rest) <- result.try(read_drawings(rest, count))
  let current_saved = list.any(drawings, fn(drawing) { drawing.0 == current })
  case rest == "" && count > 0 && current_saved {
    True -> Ok(Library(current:, drawings:))
    False -> Error(Nil)
  }
}

/// Replace the saved library. Each drawing's source is copied into the stored
/// string exactly.
pub fn save_library(library: Library) -> Nil {
  let body =
    list.fold(library.drawings, "", fn(acc, drawing) {
      let #(name, source) = drawing
      acc <> encode_chunk(name) <> encode_chunk(source)
    })
  storage_set(
    library_key,
    int.to_string(list.length(library.drawings))
      <> "\n"
      <> encode_chunk(library.current)
      <> body,
  )
}

// A chunk is its grapheme length, a newline, then that many graphemes. The
// payload is not escaped, so a source is present in the stored string verbatim.
fn encode_chunk(text: String) -> String {
  int.to_string(string.length(text)) <> "\n" <> text
}

fn read_int_line(rest: String) -> Result(#(Int, String), Nil) {
  use #(line, rest) <- result.try(string.split_once(rest, "\n"))
  use n <- result.try(int.parse(line))
  Ok(#(n, rest))
}

fn read_chunk(rest: String) -> Result(#(String, String), Nil) {
  use #(len, rest) <- result.try(read_int_line(rest))
  let total = string.length(rest)
  // Slice by grapheme. drop_start measures the prefix in UTF-8 bytes and then
  // skips that many UTF-16 units, so a character like "é" shifts the rest of
  // the library and the saved sources no longer load.
  case len >= 0 && len <= total {
    True ->
      Ok(#(string.slice(rest, 0, len), string.slice(rest, len, total - len)))
    False -> Error(Nil)
  }
}

fn read_drawings(
  rest: String,
  count: Int,
) -> Result(#(List(#(String, String)), String), Nil) {
  case count {
    0 -> Ok(#([], rest))
    _ if count > 0 -> {
      use #(name, rest) <- result.try(read_chunk(rest))
      use #(source, rest) <- result.try(read_chunk(rest))
      use #(more, rest) <- result.try(read_drawings(rest, count - 1))
      Ok(#([#(name, source), ..more], rest))
    }
    _ -> Error(Nil)
  }
}
