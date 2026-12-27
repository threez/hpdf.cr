# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.0.3] - 2026-12-27

### Fixed

- Errors raised by many methods, for example `Doc#font` or
  `Doc#load_png_image_from_file`, could not be rescued and ended the program.
  After an error that could be rescued every further call on the document failed
  with "An invalid document handle is set."; now the document stays usable.
- `Doc#attach_file` crashed the program (invalid memory access) if the file does
  not exist or cannot be read. It now raises `IO::Error`.
- Dates in time zones whose offset is not a full hour, for example `+05:30`,
  were rejected with "An invalid date-time value was set.".
- `Doc#encoder` and `Encoder#type`, `#byte_type` and `#writing_mode` did not
  compile when used.
- `Doc#load_tt_font_from_collection_file` did not compile when used.
- `Font#text_width` and `Font#measure_text` ignored the end of strings with
  characters that take more than one byte. `Page#measure_text_width` counted one
  character too many for encoded text.
- `Page#use_encoding` did not restore the encoding if its block raised.
- `Doc#load_raw_image_from_mem` and `Doc#load_raw1_bit_image` read memory behind
  the buffer, or crashed, if the buffer was too small for the given dimensions.
  They now raise `ArgumentError`.
- `Page#table` with `spacing` used half of the spacing between rows, so the table
  did not fill its rectangle, and it added the current line width of the page
  instead of the given `line_width`.
- `Page#width=` and `Page#height=` dropped the fraction, so a page could not have
  the exact size of, for example, ISO A5 (419.53 x 595.28).
- `Doc#page_by_index` reported "An error returned from Zlib." for an invalid index.

## [1.0.1] - 2026-10-11

### Changed

- Bumped the `ameba` development dependency from `~> 1.6.0` to `~> 1.7.0` and
  fixed the newly reported lint violations (`Lint/SpecEqWithBoolOrNilLiteral`,
  `Style/HeredocIndent`, `Style/RedundantNilInControlExpression`,
  `Lint/WhitespaceAroundMacroExpression`, `Style/RedundantSelf`).
- Restructured CI into separate `lint` and `test` jobs (plus a macOS job that
  now also runs lint), and updated GitHub Actions to current versions
  (`actions/checkout@v4`, `actions/cache@v4`) with shards caching.

### Fixed

- Fixed the `lib/ameba/bin/ameba` Makefile rule, which only ran
  `shards install` and never compiled the `ameba` binary, so `make lint` and
  `make fix` could not actually run.
