# shellcheck shell=bash
# Source this file to switch the CURRENT shell onto the mainline Mesa stack in /opt/mesa-main.
#   source /opt/mesa-main/mesa-env.sh on [panvk|panfrost-gl|zink|llvmpipe]
#   source /opt/mesa-main/mesa-env.sh off
#   source /opt/mesa-main/mesa-env.sh status
# Profiles (applied on top of "on"):
#   panfrost-gl  native Panfrost OpenGL/GLES + PanVK Vulkan (default)
#   zink         OpenGL/GLES through Zink on top of PanVK
#   llvmpipe     software rendering reference (GALLIUM_DRIVER=llvmpipe)
#   panvk        same env as panfrost-gl; named for Vulkan-only runs
MESA_PREFIX=${MESA_PREFIX:-/opt/mesa-main}
_mesa_env_save() {
  for v in LD_LIBRARY_PATH LIBGL_DRIVERS_PATH LIBGL_DRI3_DISABLE GBM_BACKENDS_PATH VK_ICD_FILENAMES VK_DRIVER_FILES VK_LAYER_PATH \
           EGL_PLATFORM MESA_LOADER_DRIVER_OVERRIDE GALLIUM_DRIVER __GLX_VENDOR_LIBRARY_NAME LIBVA_DRIVERS_PATH MESA_LOG_FILE_NAME; do
    eval "[ -n \"\${_MESA_SAVED_${v}+x}\" ] || { if [ -n \"\${${v}+x}\" ]; then _MESA_SAVED_${v}=\"\$${v}\"; else _MESA_SAVED_${v}=__UNSET__; fi; }"
  done
}
_mesa_env_restore() {
  for v in LD_LIBRARY_PATH LIBGL_DRIVERS_PATH LIBGL_DRI3_DISABLE GBM_BACKENDS_PATH VK_ICD_FILENAMES VK_DRIVER_FILES VK_LAYER_PATH \
           EGL_PLATFORM MESA_LOADER_DRIVER_OVERRIDE GALLIUM_DRIVER __GLX_VENDOR_LIBRARY_NAME LIBVA_DRIVERS_PATH MESA_LOG_FILE_NAME; do
    eval "if [ -n \"\${_MESA_SAVED_${v}+x}\" ]; then if [ \"\$_MESA_SAVED_${v}\" = __UNSET__ ]; then unset ${v}; else export ${v}=\"\$_MESA_SAVED_${v}\"; fi; unset _MESA_SAVED_${v}; fi"
  done
  unset MESA_MAIN_ACTIVE MESA_MAIN_PROFILE
}
case "${1:-status}" in
  on)
    _mesa_env_save
    export MESA_MAIN_ACTIVE=1
    export MESA_MAIN_PROFILE="${2:-panfrost-gl}"
    if [ "${_MESA_SAVED_LD_LIBRARY_PATH:-__UNSET__}" = __UNSET__ ] || [ -z "${_MESA_SAVED_LD_LIBRARY_PATH:-}" ]; then
      export LD_LIBRARY_PATH="$MESA_PREFIX/lib"
    else
      export LD_LIBRARY_PATH="$MESA_PREFIX/lib:$_MESA_SAVED_LD_LIBRARY_PATH"
    fi
    export LIBGL_DRIVERS_PATH="$MESA_PREFIX/lib/dri"
    export GBM_BACKENDS_PATH="$MESA_PREFIX/lib/gbm"
    export LIBVA_DRIVERS_PATH="$MESA_PREFIX/lib/dri"
    export VK_ICD_FILENAMES="$MESA_PREFIX/share/vulkan/icd.d/panfrost_icd.aarch64.json"
    export VK_DRIVER_FILES="$VK_ICD_FILENAMES"
    export VK_LAYER_PATH="$MESA_PREFIX/share/vulkan/implicit_layer.d:$MESA_PREFIX/share/vulkan/explicit_layer.d"
    unset MESA_LOADER_DRIVER_OVERRIDE GALLIUM_DRIVER
    case "$MESA_MAIN_PROFILE" in
      zink)     export MESA_LOADER_DRIVER_OVERRIDE=zink ;;
      llvmpipe) export GALLIUM_DRIVER=llvmpipe ;;
      panfrost-gl|panvk) ;;
      *) echo "mesa-env: unknown profile '$MESA_MAIN_PROFILE'" >&2 ;;
    esac
    ;;
  off) _mesa_env_restore ;;
  status|*)
    if [ -n "${MESA_MAIN_ACTIVE:-}" ]; then echo "mesa-main: ON profile=$MESA_MAIN_PROFILE prefix=$MESA_PREFIX"; else echo "mesa-main: OFF (system Mesa)"; fi
    echo "  LD_LIBRARY_PATH=${LD_LIBRARY_PATH:-} VK_ICD_FILENAMES=${VK_ICD_FILENAMES:-} MESA_LOADER_DRIVER_OVERRIDE=${MESA_LOADER_DRIVER_OVERRIDE:-} GALLIUM_DRIVER=${GALLIUM_DRIVER:-}"
    ;;
esac
