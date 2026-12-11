#!/bin/bash
# Per-monitor workspaces for AeroSpace.
#
#   ws.sh focus N   -> show workspace N of the monitor that has focus
#   ws.sh move  N   -> send the focused window to workspace N of that monitor
#
# AeroSpace workspaces are global, so each monitor gets its own set:
#   external monitor (or the only monitor)  -> 1 .. 10
#   built-in display while another is plugged -> b1 .. b10
# The sets are pinned to their monitor by workspace-to-monitor-force-assignment
# in ~/.aerospace.toml.
set -u
PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
action="${1:-focus}"
n="${2:-1}"

prefix=""
if [ "$(aerospace list-monitors --count)" -gt 1 ]; then
  case "$(aerospace list-monitors --focused --format '%{monitor-name}')" in
    *Built-in*|*built-in*|*intégré*) prefix="b" ;;
  esac
else
  # Laptop alone: windows left on the built-in set would be unreachable, bring them back.
  for id in $(aerospace list-windows --workspace "b$n" --format '%{window-id}' 2>/dev/null); do
    aerospace move-node-to-workspace --window-id "$id" "$n"
  done
fi

case "$action" in
  move) aerospace move-node-to-workspace --focus-follows-window "$prefix$n" ;;
  *)    aerospace workspace "$prefix$n" ;;
esac
