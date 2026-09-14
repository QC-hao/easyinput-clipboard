#!/bin/sh
set -eu

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
project_dir=$(CDPATH= cd -- "$script_dir/.." && pwd)
output_dir="$project_dir/native/bin"

mkdir -p "$output_dir"
xcrun swiftc \
  -O \
  -framework AppKit \
  -framework ApplicationServices \
  "$project_dir/native/focus-restorer.swift" \
  -o "$output_dir/easyinput-codex-focus"

xcrun swiftc \
  -O \
  -framework AppKit \
  -framework ApplicationServices \
  -framework IOKit \
  -framework Security \
  "$project_dir/native/clipboard-controller.swift" \
  -o "$output_dir/easyinput-clipboard-controller"
