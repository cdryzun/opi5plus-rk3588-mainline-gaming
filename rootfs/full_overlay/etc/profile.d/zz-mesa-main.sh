# Enable mainline Mesa 26.3.3 (/opt/mesa-main) for interactive bash shells.
case "$-" in
  *i*)
    if [ -n "${BASH_VERSION:-}" ] && [ -r /opt/mesa-main/mesa-env.sh ]; then
      # shellcheck source=/dev/null
      . /opt/mesa-main/mesa-env.sh on
    fi
    ;;
esac
