#!/bin/bash
# Rebuild SbarLua against the currently linked Homebrew lua.
#
# Run this if sketchybar's bar shows up empty / `sketchybar --query bar` reports
# "drawing": "off". That symptom means sketchybarrc crashed: sketchybar.so is an
# ABI-compiled Lua C module, so any Homebrew lua major/minor bump (e.g. 5.4 -> 5.5)
# makes `require("sketchybar")` segfault (exit 139) and the config never loads.
#
# Note: the build must use Apple clang. A `clang` from Homebrew llvm on PATH has no
# default -isysroot and fails with "'stdio.h' file not found".
set -euo pipefail

build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT

echo "==> lua: $(lua -v 2>&1)"
git clone --depth 1 https://github.com/FelixKratz/SbarLua.git "$build_dir/SbarLua"
PATH=/usr/bin:/bin:/usr/sbin:/sbin make -C "$build_dir/SbarLua"
PATH=/usr/bin:/bin:/usr/sbin:/sbin make -C "$build_dir/SbarLua" install

echo "==> verifying require()"
lua -e 'package.cpath = package.cpath .. ";" .. os.getenv("HOME") .. "/.local/share/sketchybar_lua/?.so"
        assert(type(require("sketchybar")) == "table")
        print("require(\"sketchybar\") OK")'

brew services restart sketchybar
sleep 3
sketchybar --query bar | grep '"drawing"'
