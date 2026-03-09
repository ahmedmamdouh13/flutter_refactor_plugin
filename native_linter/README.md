# Native Linter (Rust)

This directory contains a high-performance Rust implementation of the `prefer_declarative_over_widget_nesting` lint rule.

## Prerequisites

- [Rust](https://www.rust-lang.org/tools/install) (latest stable version)

## Building

Run the build script from the project root:

```bash
./scripts/build_rust.sh
```

This will compile the binary to `native_linter/target/release/native_linter`.

## Usage

### Standalone

You can run the linter directly from the command line:

```bash
./native_linter/target/release/native_linter --path lib/
```

Options:
- `--path <PATH>`: File or directory to lint (default: `.`)
- `--format <FORMAT>`: Output format, `text` (default) or `json`.

### Integration with Dart Plugin

The Dart plugin (`lib/rules/prefer_declarative_over_widget_nesting.dart`) is configured to automatically invoke this binary if it exists at `native_linter/target/release/native_linter`.

If the binary is found, the Dart plugin will delegate the analysis to the Rust tool and report errors in the IDE.
If the binary is NOT found, the Dart plugin will do nothing (since the old logic was replaced).

**Note:** You MUST build the Rust binary for the lint to work in the IDE!
