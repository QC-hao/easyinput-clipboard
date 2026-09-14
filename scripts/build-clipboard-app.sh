#!/bin/sh
set -eu

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
project_dir=$(CDPATH= cd -- "$script_dir/.." && pwd)
app_dir="$project_dir/dist/EasyInput Clipboard.app"

"$script_dir/build-native-helper.sh"
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources"
cp "$project_dir/native/EasyInputClipboard-Info.plist" "$app_dir/Contents/Info.plist"
cp "$project_dir/native/bin/easyinput-clipboard-controller" "$app_dir/Contents/MacOS/EasyInputClipboard"
cp "$project_dir/native/resources/knob-background-v2.png" "$app_dir/Contents/Resources/knob-background-v2.png"
chmod 755 "$app_dir/Contents/MacOS/EasyInputClipboard"
codesign --force --deep --sign - "$app_dir"
codesign --verify --deep --strict "$app_dir"
