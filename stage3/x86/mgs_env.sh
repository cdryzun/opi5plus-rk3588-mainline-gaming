# mgs_env.sh - sourced by setup_prefix.sh / run_demo.sh. Not executable on its own.
# Layout (after extracting wine-dxvk-vkd3d-x86_64.tar.zst to /opt):  $MGS_X86_ROOT = /opt/mgs-x86
#   wine/bin/wine  dxvk/x64/*.dll  vkd3d-proton/x64/*.dll  tests/*.exe  setup_prefix.sh  run_demo.sh
MGS_X86_ROOT="${MGS_X86_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
MGS_STAGE3="${MGS_STAGE3:-/opt/mgs-stage3}"
MGS_ROOTFS_MNT="${MGS_ROOTFS_MNT:-/mnt/x86root}"     # mount point of fex-rootfs-x86_64.erofs
MGS_WINE="$MGS_X86_ROOT/wine"
MGS_RUNNER="${MGS_RUNNER:-auto}"                       # auto|box64|fex|native
MGS_EMU=()
if [ -d "$MGS_STAGE3/bin" ]; then
  case ":$PATH:" in *":$MGS_STAGE3/bin:"*) ;; *) export PATH="$MGS_STAGE3/bin:$PATH";; esac
fi

mgs_die() { echo "error: $*" >&2; exit 1; }

mgs_select_runner() {
  if [ "$MGS_RUNNER" = auto ]; then
    if [ "$(uname -m)" = x86_64 ]; then MGS_RUNNER=native
    elif command -v box64 >/dev/null; then MGS_RUNNER=box64
    elif command -v FEXInterpreter >/dev/null; then MGS_RUNNER=fex
    else mgs_die "no emulator found: install box64 or FEX, or pass --runner"; fi
  fi
  case "$MGS_RUNNER" in
    box64)  command -v box64 >/dev/null || mgs_die "box64 not in PATH"; MGS_EMU=(box64);;
    fex)    command -v FEXInterpreter >/dev/null || mgs_die "FEXInterpreter not in PATH"; MGS_EMU=(FEXInterpreter);;
    native) MGS_EMU=();;
    *) mgs_die "unknown runner '$MGS_RUNNER' (box64|fex|native)";;
  esac
}

# mgs_export_env <prefix>
mgs_export_env() {
  export WINEPREFIX="$1" WINEARCH=win64
  export WINEDEBUG="${WINEDEBUG:--all}"
  export WINESERVER="$MGS_WINE/bin/wineserver"
  # No mono/gecko (4 GiB board!), no desktop-menu spawning; DXVK/vkd3d-proton native first.
  export WINEDLLOVERRIDES="mscoree,mshtml,winemenubuilder.exe=d;d3d9,d3d10core,d3d11,dxgi,d3d12,d3d12core=n,b"
  export DXVK_LOG_LEVEL="${DXVK_LOG_LEVEL:-warn}" DXVK_LOG_PATH="${DXVK_LOG_PATH:-none}"
  export DXVK_STATE_CACHE_PATH="$WINEPREFIX/dxvk-cache"
  export VKD3D_DEBUG="${VKD3D_DEBUG:-warn}" VKD3D_SHADER_CACHE_PATH="$WINEPREFIX/vkd3d-cache"
  export __GL_SHADER_DISK_CACHE=0
  case "$MGS_RUNNER" in
    box64)
      export BOX64_NOBANNER=1 BOX64_LOG="${BOX64_LOG:-0}" BOX64_PATH="$MGS_WINE/bin"
      export BOX64_LD_LIBRARY_PATH="$MGS_ROOTFS_MNT/usr/lib/x86_64-linux-gnu:$MGS_ROOTFS_MNT/lib/x86_64-linux-gnu:$MGS_WINE/lib:$MGS_WINE/lib/wine/x86_64-unix${BOX64_LD_LIBRARY_PATH:+:$BOX64_LD_LIBRARY_PATH}";;
    fex)
      # RootFS / thunk paths come from ~/.fex-emu/Config.json (see README); nothing to export.
      :;;
  esac
}

mgs_wine() { "${MGS_EMU[@]}" "$MGS_WINE/bin/wine" "$@"; }
mgs_wineserver() { "${MGS_EMU[@]}" "$WINESERVER" "$@"; }
