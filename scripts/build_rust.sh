#!/bin/bash
set -e

# Navigate to the native_linter directory
cd "$(dirname "$0")/../native_linter"

echo "Building Rust linter..."
cargo build --release

echo "Build complete. Binary is at native_linter/target/release/native_linter"
