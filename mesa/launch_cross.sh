#!/usr/bin/env bash
# On the x86_64 build host: detached cross build. Usage: launch_cross.sh <mesa-src-dir-name> [jobs]   -> log mesa/cross-<name>.log
set -eu
ROOT=${ROOT:-/var/tmp/opi5p-mainline-gaming}; N=${1:?src dir name, e.g. src-26.3.3}; J=${2:-10}
cd "$ROOT"
setsid nohup bash -c "gamestack/repo/builder/run_in_builder.sh env MESA_SRC=$ROOT/mesa/$N JOBS=$J bash gamestack/repo/mesa/build_mesa.sh > mesa/cross-$N.log 2>&1" >/dev/null 2>&1 </dev/null &
echo launched
