#!/usr/bin/env bash
set -Eeuo pipefail
# With a stricter one, sudo cmake --install would make folders in /usr that only root can read.
umask 022
# A shell of su or sudo -u doesn't have it, and systemctl --user needs it to reach the user manager.
RUNTIME_DIR="${FLOTSAM_INSTALLER_RUNTIME_DIR:-/run/user/$EUID}"
if [[ -z "${XDG_RUNTIME_DIR:-}" && -d "$RUNTIME_DIR" ]]; then
  export XDG_RUNTIME_DIR="$RUNTIME_DIR"
fi

SCRIPT_NAME="$(basename "$0")"
readonly SCRIPT_NAME
readonly PREFIX="/usr"
readonly STATE_DIR="${FLOTSAM_INSTALLER_STATE_DIR:-/var/lib/flotsam}"
readonly INSTALL_MANIFEST="$STATE_DIR/install-manifest.txt"
readonly QUICKSHELL_BUILD_INFO="$STATE_DIR/quickshell-source-build.txt"
readonly QUICKSHELL_INSTALL_MANIFEST="$STATE_DIR/quickshell-install-manifest.txt"
readonly INSTALLED_BUILD_DEPS="$STATE_DIR/installed-build-deps.txt"
readonly INSTALLED_RUNTIME_DEPS="$STATE_DIR/installed-runtime-deps.txt"
# Packages that were there as dependencies, which the install marked as the user's.
readonly USER_MARKED_DEPS="$STATE_DIR/user-marked-deps.txt"
# flotsam's name before 0.1.0.
readonly OLD_STATE_DIR="${FLOTSAM_INSTALLER_OLD_STATE_DIR:-/var/lib/tide-island}"
readonly OLD_INSTALL_MANIFEST="$OLD_STATE_DIR/install-manifest.txt"
readonly QUICKSHELL_REPOSITORY="https://git.outfoxxed.me/quickshell/quickshell.git"
readonly QUICKSHELL_MIRROR="https://github.com/quickshell-mirror/quickshell.git"
readonly QUICKSHELL_VERSION="v0.3.2"
readonly QUICKSHELL_COMMIT="4f508be500dea6e5732cc3d50382a0048b17e7b1"

INSTALL_DEPENDENCIES=1
CHECK_DEPS=0
CLEAN_BUILD_DEPS=0
KEEP_BUILD_DEPS=0
REMOVE_DEPS=0
QUICKSHELL_MODE="auto"
QUICKSHELL_SKIP_REQUESTED=0
QUICKSHELL_FORCE_REQUESTED=0
ENABLE_SERVICE=1
UNINSTALL=0
DRY_RUN=0
ASSUME_YES=0
FORCE=0
SERVICE_WAS_ACTIVE=0
PREVIOUS_INSTALL=0
FROM_OLD=0
OLD_SERVICE_ENABLED=0
# The name of an island that was stopped and that the service did not start: Tide Island or flotsam.
STOPPED_ISLAND=""
OLD_PACKAGE=""
FLOTSAM_STARTED=0
# How flotsam starts if it doesn't run now, and that its service stays disabled: said at the end.
START_NOTE=""
SERVICE_NOTE=""
LOGIN_NOTE=""

restore_service_after_error() {
  local status=$?
  trap - ERR
  if ((SERVICE_WAS_ACTIVE)) && command -v systemctl >/dev/null 2>&1; then
    systemctl --user start flotsam.service >/dev/null 2>&1 || true
  elif [[ -n "$STOPPED_ISLAND" ]]; then
    print_start_hint >&2
  fi
  exit "$status"
}

trap restore_service_after_error ERR

print_start_hint() {
  ((!UNINSTALL)) || return 0
  ((FLOTSAM_STARTED)) \
    || printf '\n%s%s\n' "${STOPPED_ISLAND:+$STOPPED_ISLAND was stopped. }" "${START_NOTE:-Start flotsam with: flotsam}"
  [[ -z "$SERVICE_NOTE" ]] || printf '\n%s\n' "$SERVICE_NOTE"
  [[ -z "$LOGIN_NOTE" ]] || printf '\n%s\n' "$LOGIN_NOTE"
}

log() {
  printf '\n==> %s\n' "$*"
}

warn() {
  printf 'Warning: %s\n' "$*" >&2
}

die() {
  printf 'Error: %s\n' "$*" >&2
  exit 1
}

print_command() {
  printf '  +'
  printf ' %q' "$@"
  printf '\n'
}

run() {
  if ((DRY_RUN)); then
    print_command "$@"
    return 0
  fi
  "$@"
}

usage() {
  cat <<EOF
Usage: $SCRIPT_NAME [options]

Build, install, check dependencies, and manage flotsam from source to /usr.
Run this script as a regular desktop user; it requests sudo when needed.

Options:
  --check-deps            Inspect system for required and optional feature tools.
  --skip-deps             Do not install distribution packages.
  --skip-quickshell       Require an existing /usr/bin/quickshell.
  --force-build-quickshell
                          Rebuild the pinned Quickshell version from source.
  --clean-build-deps      Automatically uninstall build-only dependencies post-build.
  --keep-build-deps       Keep build-only dependencies without prompting.
  --remove-deps           With --uninstall: automatically remove installed dependencies.
  --no-service            Do not enable or start the systemd user service.
  --uninstall             Remove the source-installed flotsam files and clean up.
  --dry-run               Print actions without changing the system.
  --force                 Allow Arch/source-package conflicts and overwrite.
  -y, --yes               Do not ask for confirmation. Build-only dependencies stay without
                          --clean-build-deps.
  -h, --help              Show this help.

Supported dependency installers: pacman, apt, dnf, and zypper.
For other Linux distributions, install dependencies yourself and use --skip-deps.
EOF
}

parse_args() {
  while (($#)); do
    case "$1" in
      --check-deps)
        CHECK_DEPS=1
        ;;
      --clean-build-deps)
        CLEAN_BUILD_DEPS=1
        ;;
      --keep-build-deps)
        KEEP_BUILD_DEPS=1
        ;;
      --remove-deps)
        REMOVE_DEPS=1
        ;;
      --skip-deps)
        INSTALL_DEPENDENCIES=0
        ;;
      --skip-quickshell)
        QUICKSHELL_MODE="skip"
        QUICKSHELL_SKIP_REQUESTED=1
        ;;
      --force-build-quickshell)
        QUICKSHELL_MODE="force"
        QUICKSHELL_FORCE_REQUESTED=1
        ;;
      --no-service)
        ENABLE_SERVICE=0
        ;;
      --uninstall)
        UNINSTALL=1
        ;;
      --dry-run)
        DRY_RUN=1
        ;;
      --force)
        FORCE=1
        ;;
      -y|--yes)
        ASSUME_YES=1
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        die "unknown option: $1"
        ;;
    esac
    shift
  done

  if ((QUICKSHELL_SKIP_REQUESTED && QUICKSHELL_FORCE_REQUESTED)); then
    die "--skip-quickshell and --force-build-quickshell cannot be used together"
  fi

}

repo_root() {
  local script_dir
  script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
  [[ -f "$script_dir/CMakeLists.txt" ]] || die "CMakeLists.txt was not found next to $SCRIPT_NAME"
  printf '%s\n' "$script_dir"
}

load_os_release() {
  local os_release="${FLOTSAM_INSTALLER_OS_RELEASE:-/etc/os-release}"
  [[ -r "$os_release" ]] || die "cannot read $os_release"

  ID=""
  ID_LIKE=""
  VERSION_ID=""
  # /etc/os-release is the standard shell-compatible distribution metadata file.
  # shellcheck disable=SC1090
  source "$os_release"
  ID="${ID,,}"
  ID_LIKE=" ${ID_LIKE,,} "

  case "$ID" in
    debian|ubuntu|linuxmint|pop|elementary|zorin)
      DISTRO_FAMILY="apt"
      ;;
    fedora|rhel|centos|rocky|almalinux|ultramarine|nobara)
      DISTRO_FAMILY="dnf"
      ;;
    opensuse*|sles)
      DISTRO_FAMILY="zypper"
      ;;
    arch|endeavouros|manjaro|cachyos|garuda)
      DISTRO_FAMILY="arch"
      ;;
    *)
      if [[ "$ID_LIKE" == *" debian "* || "$ID_LIKE" == *" ubuntu "* ]]; then
        DISTRO_FAMILY="apt"
      elif [[ "$ID_LIKE" == *" fedora "* || "$ID_LIKE" == *" rhel "* ]]; then
        DISTRO_FAMILY="dnf"
      elif [[ "$ID_LIKE" == *" suse "* ]]; then
        DISTRO_FAMILY="zypper"
      elif [[ "$ID_LIKE" == *" arch "* ]]; then
        DISTRO_FAMILY="arch"
      else
        DISTRO_FAMILY="unknown"
      fi
      ;;
  esac
}

on_gnome() {
  [[ ":${XDG_CURRENT_DESKTOP:-}:" == *:GNOME:* ]]
}

confirm() {
  ! on_gnome || warn "flotsam can't run on GNOME, which has no layer shell; install it only if you also use another desktop"
  ((ASSUME_YES || DRY_RUN)) && return 0
  [[ -t 0 ]] || die "confirmation requires a terminal; rerun with --yes"
  printf 'Install flotsam to /usr on %s %s? [y/N] ' "$ID" "${VERSION_ID:-}"
  local answer
  read -r answer
  [[ "$answer" == "y" || "$answer" == "Y" ]] || die "installation canceled"
}

# Systems the installer can't serve, refused before anything is installed.
check_supported_system() {
  [[ ! -e "${FLOTSAM_INSTALLER_OSTREE_MARKER:-/run/ostree-booted}" ]] \
    || die "/usr is read-only here (Silverblue, Bazzite, ...): not supported"
  if [[ "$DISTRO_FAMILY" == "apt" ]] && ((INSTALL_DEPENDENCIES)); then
    local qt
    qt="$(LC_ALL=C apt-cache policy qt6-base-dev 2>/dev/null | sed -n 's/^  Candidate: //p')" || true
    qt="${qt#*:}"
    qt="${qt%%[-+~]*}"
    [[ ! "$qt" =~ ^[0-9] ]] || version_at_least "$qt" "6.6.0" \
      || die "Qt $qt is too old: Debian 12, Ubuntu 24.04 and older: not supported"
  fi
}

require_regular_user() {
  if ((EUID == 0 && !DRY_RUN)); then
    die "run this installer as your regular desktop user, not as root"
  fi
  if ((!DRY_RUN)); then
    command -v sudo >/dev/null 2>&1 || die "sudo is required for the fixed /usr installation"
  fi
}

sudo_init() {
  ((DRY_RUN)) && return 0
  sudo -v
}

package_install_conflict() {
  ((FORCE || DRY_RUN)) && return 0

  if command -v pacman >/dev/null 2>&1 && pacman -Q flotsam >/dev/null 2>&1; then
    die "the pacman/AUR flotsam package is installed; remove it first (e.g. sudo pacman -R flotsam) or use --force"
  fi
  if command -v dpkg-query >/dev/null 2>&1 \
      && dpkg-query -W -f='${Status}' flotsam 2>/dev/null | grep 'install ok installed' >/dev/null; then
    die "a dpkg-managed flotsam package is installed; remove it first (or use --force)"
  fi
  if command -v rpm >/dev/null 2>&1 && rpm -q flotsam >/dev/null 2>&1; then
    die "an RPM-managed flotsam package is installed; remove it first (or use --force)"
  fi
}

is_package_installed() {
  local package="$1"
  case "$DISTRO_FAMILY" in
    arch)
      pacman -Q "$package" >/dev/null 2>&1
      ;;
    apt)
      dpkg-query -W -f='${Status}' "$package" 2>/dev/null | grep 'install ok installed' >/dev/null
      ;;
    dnf|zypper)
      rpm -q "$package" >/dev/null 2>&1
      ;;
    *)
      return 1
      ;;
  esac
}

is_package_available() {
  local package="$1"
  case "$DISTRO_FAMILY" in
    arch)
      pacman -Si "$package" >/dev/null 2>&1
      ;;
    apt)
      # apt-cache show also knows names that only other packages mention. Not grep -q: apt-cache
      # writing on into the closed pipe fails the pipeline under pipefail.
      LC_ALL=C apt-cache policy "$package" 2>/dev/null | awk '/^  Candidate: [^(]/ { found = 1 } END { exit !found }'
      ;;
    dnf)
      rpm -q "$package" >/dev/null 2>&1 || dnf -q list "$package" >/dev/null 2>&1
      ;;
    zypper)
      # Not grep -q, which stops reading: see apt.
      rpm -q "$package" >/dev/null 2>&1 \
        || zypper --xmlout --non-interactive search --match-exact --type package "$package" 2>/dev/null \
          | grep -F "name=\"$package\"" >/dev/null
      ;;
    *)
      return 0
      ;;
  esac
}

record_installed_packages() {
  local type="$1"
  shift
  local packages=("$@")
  ((${#packages[@]} > 0)) || return 0
  ((DRY_RUN)) && return 0

  local target_file
  if [[ "$type" == "build" ]]; then
    target_file="$INSTALLED_BUILD_DEPS"
  elif [[ "$type" == "marked" ]]; then
    target_file="$USER_MARKED_DEPS"
  else
    target_file="$INSTALLED_RUNTIME_DEPS"
  fi

  local existing=()
  if [[ -r "$target_file" ]]; then
    mapfile -t existing < "$target_file"
  fi

  local to_write=()
  local pkg
  for pkg in "${existing[@]}" "${packages[@]}"; do
    [[ -n "$pkg" ]] || continue
    local dup=0
    for w in "${to_write[@]}"; do
      if [[ "$w" == "$pkg" ]]; then
        dup=1
        break
      fi
    done
    ((dup)) || to_write+=("$pkg")
  done

  local tmp_file
  tmp_file="$(mktemp)"
  printf '%s\n' "${to_write[@]}" > "$tmp_file"
  sudo install -d -m 0755 "$STATE_DIR"
  sudo install -m 0644 "$tmp_file" "$target_file"
  rm -f "$tmp_file"
}

# The packages that came in as dependencies. Without an answer every package counts as asked for.
auto_installed_packages() {
  case "$DISTRO_FAMILY" in
    # With the architecture for another one's, as in apt-get's list.
    apt) apt-mark showauto ;;
    dnf) dnf -q repoquery --installed --qf '%{name} %{reason}\n' | awk '$2 ~ /^([Dd]ependency|[Ww]eak)/ { print $1 }' ;;
    zypper) grep -v '^#' /var/lib/zypp/AutoInstalled ;;
  esac 2>/dev/null || true
}

# The installed packages that need this one; fails on any other answer. rpm answers in the user's
# language unless LC_ALL=C. --allmatches: a name can be installed for two architectures, and dnf
# remove takes both.
rpm_dependents() {
  local answer
  answer="$(LC_ALL=C rpm -e --test --allmatches "$1" 2>&1)" && return 0
  ! grep -v -e '^error: Failed dependencies:$' -e ' is needed by (installed) ' <<< "$answer" >/dev/null || return 1
  sed -n 's/^.* is needed by (installed) //p' <<< "$answer" | xargs -r rpm -q --qf '%{NAME}\n'
}

# The installed packages that recommend this one.
recommenders() {
  case "$DISTRO_FAMILY" in
    apt)
      apt-cache rdepends --installed --no-depends --no-pre-depends --no-suggests --no-conflicts --no-breaks \
        --no-replaces --no-enhances "$1" 2>/dev/null | sed -n 's/^  |\{0,1\}\([^ ]*\)$/\1/p'
      ;;
    dnf|zypper) rpm -q --whatrecommends "$1" --qf '%{NAME}\n' 2>/dev/null | grep -v ' ' ;;
  esac || true
}

# The packages whose removal takes along only packages that came in as dependencies, and none that
# a program the user installed recommends: apt-get, dnf and zypper remove also what needs them, and
# what needs that. (pacman -Ru keeps those itself.)
packages_nothing_else_needs() {
  if [[ "$DISTRO_FAMILY" != apt && "$DISTRO_FAMILY" != dnf && "$DISTRO_FAMILY" != zypper ]]; then
    printf '%s\n' "$@"
    return
  fi
  local -A ours=() auto=() dependents=() taken=() unknown=()
  local pkg name dependent blocked queue=() kept=() removed
  for pkg in "$@"; do
    ours[$pkg]=1
  done
  # --remove-deps removes all that flotsam installed: its packages don't keep each other.
  if ((UNINSTALL && REMOVE_DEPS)); then
    while IFS= read -r name; do
      ours[$name]=1
    done < <(still_installed "$INSTALLED_BUILD_DEPS" :; still_installed "$INSTALLED_RUNTIME_DEPS" :)
  fi
  while IFS= read -r name; do
    [[ -z "$name" ]] || auto[$name]=1
  done < <(auto_installed_packages)
  for pkg in "$@"; do
    blocked=0
    if [[ "$DISTRO_FAMILY" == apt ]]; then
      # Without an answer it stays.
      removed="$(apt-get -s remove "$pkg" 2>/dev/null)" || blocked=1
      while ((!blocked)) && read -r name; do
        for dependent in "$name" $(recommenders "$name"); do
          [[ -n "${ours[$dependent]:-}${auto[$dependent]:-}" ]] || blocked=1
        done
      done < <(sed -n 's/^Remv \([^ ]*\).*/\1/p' <<< "$removed")
    else
      taken=()
      queue=("$pkg")
      while ((${#queue[@]} && !blocked)); do
        name="${queue[0]}"
        queue=("${queue[@]:1}")
        for dependent in $(recommenders "$name"); do
          [[ -n "${ours[$dependent]:-}${auto[$dependent]:-}" ]] || blocked=1
        done
        if [[ ! -v "dependents[$name]" ]]; then
          dependents[$name]="$(rpm_dependents "$name")" || unknown[$name]=1
        fi
        [[ -z "${unknown[$name]:-}" ]] || blocked=1
        for dependent in ${dependents[$name]}; do
          [[ -z "${taken[$dependent]:-}" ]] || continue
          taken[$dependent]=1
          queue+=("$dependent")
          [[ -n "${ours[$dependent]:-}${auto[$dependent]:-}" ]] || blocked=1
        done
      done
    fi
    if ((blocked)); then
      kept+=("$pkg")
    else
      printf '%s\n' "$pkg"
    fi
  done
  ((${#kept[@]} == 0)) || log "Keeping packages that other programs need: ${kept[*]}" >&2
}

# still_installed <record> <function>: the packages in the record that are still installed, without
# those the function lists, which stay on purpose.
still_installed() {
  local pkg
  [[ -r "$1" ]] || return 0
  while IFS= read -r pkg; do
    if is_package_installed "$pkg"; then
      printf '%s\n' "$pkg"
    fi
  done < <(grep -vxF -f <("$2") "$1" || true)
}

remove_distribution_packages() {
  local pkgs=("$@")
  ((${#pkgs[@]} > 0)) || return 0

  case "$DISTRO_FAMILY" in
    arch)
      if ((DRY_RUN)); then
        print_command sudo pacman -Ru --noconfirm "${pkgs[@]}"
      else
        sudo pacman -Ru --noconfirm "${pkgs[@]}" || warn "Failed to remove some packages: ${pkgs[*]}"
      fi
      ;;
    apt)
      if ((DRY_RUN)); then
        print_command sudo env DEBIAN_FRONTEND=noninteractive apt-get remove -y "${pkgs[@]}"
      else
        sudo env DEBIAN_FRONTEND=noninteractive apt-get remove -y "${pkgs[@]}" || warn "Failed to remove some packages: ${pkgs[*]}"
      fi
      ;;
    dnf)
      if ((DRY_RUN)); then
        print_command sudo dnf remove -y --setopt=clean_requirements_on_remove=0 "${pkgs[@]}"
      else
        sudo dnf remove -y --setopt=clean_requirements_on_remove=0 "${pkgs[@]}" \
          || warn "Failed to remove some packages: ${pkgs[*]}"
      fi
      ;;
    zypper)
      if ((DRY_RUN)); then
        print_command sudo zypper --non-interactive remove "${pkgs[@]}"
      else
        sudo zypper --non-interactive remove "${pkgs[@]}" || warn "Failed to remove some packages: ${pkgs[*]}"
      fi
      ;;
    *)
      warn "Unknown distro family '$DISTRO_FAMILY'; please remove packages manually: ${pkgs[*]}"
      ;;
  esac
}

clean_build_dependencies() {
  ((DRY_RUN)) && return 0
  local build_pkgs=()
  # Some runtime packages are in both lists, and older installers recorded jemalloc as build-only.
  mapfile -t build_pkgs < <(still_installed "$INSTALLED_BUILD_DEPS" distribution_runtime_packages)
  ((${#build_pkgs[@]} > 0)) || return 0

  log "Build-time dependencies were installed purely for compilation: ${build_pkgs[*]}"
  local remove=0
  if ((CLEAN_BUILD_DEPS)); then
    remove=1
  elif ((KEEP_BUILD_DEPS)); then
    remove=0
  elif [[ -t 0 && ASSUME_YES -eq 0 ]]; then
    printf 'Remove build-only packages that are no longer needed? [y/N] '
    local answer
    read -r answer
    [[ "$answer" == "y" || "$answer" == "Y" ]] && remove=1
  fi

  if ((remove)); then
    log "Uninstalling build-only dependencies"
    local removable=()
    mapfile -t removable < <(packages_nothing_else_needs "${build_pkgs[@]}")
    remove_distribution_packages "${removable[@]}"
    # What other programs need, or what could not be removed, stays in the record.
    mapfile -t build_pkgs < <(still_installed "$INSTALLED_BUILD_DEPS" distribution_runtime_packages)
    run sudo rm -f -- "$INSTALLED_BUILD_DEPS"
    record_installed_packages build "${build_pkgs[@]}"
  else
    log "Keeping build-only dependencies (tracked in $INSTALLED_BUILD_DEPS for future cleanup)"
  fi
}

# The libraries among them, which --remove-deps leaves installed.
distribution_runtime_libraries() {
  case "$DISTRO_FAMILY" in
    arch)
      printf '%s\n' \
        qt6-base qt6-declarative qt6-5compat qt6-wayland \
        qt6-shadertools qt6-svg jemalloc \
        libdrm wayland wayland-protocols mesa
      ;;
    apt)
      printf '%s\n' \
        qml6-module-qt5compat-graphicaleffects \
        qml6-module-qtquick-controls qml6-module-qtquick-dialogs qml6-module-qtcore \
        qt6-wayland libqt6svg6 libqt6concurrent6 libqt6widgets6 libjemalloc2
      ;;
    dnf)
      printf '%s\n' \
        qt6-qt5compat qt6-qtdeclarative qt6-qtwayland qt6-qtsvg qt6-qtshadertools jemalloc
      ;;
    zypper)
      printf '%s\n' \
        qt6-qt5compat-imports libjemalloc2
      ;;
  esac
}

# What the island and an own Quickshell build need at run time. Named, so that a later autoremove
# keeps the libraries that came in with the -devel packages.
distribution_runtime_packages() {
  distribution_runtime_libraries
  case "$DISTRO_FAMILY" in
    arch)
      printf '%s\n' \
        wireplumber pipewire pipewire-audio libpulse \
        brightnessctl upower bluez bluez-utils \
        polkit networkmanager wl-clipboard cliphist \
        psmisc cava sound-theme-freedesktop
      ;;
    apt)
      printf '%s\n' \
        wireplumber pipewire pipewire-bin pulseaudio-utils brightnessctl dbus upower bluez \
        pkexec polkitd network-manager wl-clipboard cliphist \
        psmisc cava sound-theme-freedesktop
      ;;
    dnf)
      printf '%s\n' \
        wireplumber pipewire pipewire-utils pulseaudio-utils brightnessctl dbus-daemon upower bluez bluez-tools \
        polkit NetworkManager wl-clipboard cliphist util-linux \
        psmisc cava sound-theme-freedesktop
      ;;
    zypper)
      printf '%s\n' \
        wireplumber pipewire pipewire-tools pulseaudio-utils brightnessctl dbus-1 upower bluez \
        polkit pkexec NetworkManager wl-clipboard cliphist \
        psmisc cava sound-theme-freedesktop
      ;;
  esac
}

pacman_install_dependencies() {
  local build_packages=(
    git base-devel cmake ninja pkgconf
    vulkan-headers cli11 spirv-tools
  )
  local runtime_packages=()
  mapfile -t runtime_packages < <(distribution_runtime_packages)
  # Not over a Quickshell that is there already (an own build or AUR's quickshell-git makes pacman abort).
  if [[ "$QUICKSHELL_MODE" != "force" ]] && ! command -v quickshell >/dev/null 2>&1; then
    runtime_packages+=(quickshell)
  fi
  local packages=("${build_packages[@]}" "${runtime_packages[@]}")

  log "Installing Arch Linux build and runtime dependencies"
  if ((DRY_RUN)); then
    run sudo pacman -S --needed --noconfirm "${packages[@]}"
    return
  fi

  local available=()
  local missing=()
  local new_build=()
  local new_runtime=()
  local package

  for package in "${build_packages[@]}"; do
    if is_package_available "$package"; then
      available+=("$package")
      if ! is_package_installed "$package"; then
        new_build+=("$package")
      fi
    else
      missing+=("$package")
    fi
  done

  for package in "${runtime_packages[@]}"; do
    if is_package_available "$package"; then
      available+=("$package")
      if ! is_package_installed "$package"; then
        new_runtime+=("$package")
      fi
    else
      missing+=("$package")
    fi
  done

  if ((${#available[@]} > 0)); then
    sudo pacman -S --needed --noconfirm "${available[@]}"
    ((${#new_build[@]} > 0)) && record_installed_packages "build" "${new_build[@]}"
    ((${#new_runtime[@]} > 0)) && record_installed_packages "runtime" "${new_runtime[@]}"
  fi

  ((${#missing[@]} == 0)) \
    || warn "packages unavailable in enabled pacman repositories: ${missing[*]}"
}

apt_install_dependencies() {
  local build_packages=(
    git build-essential cmake ninja-build pkg-config
    qt6-base-dev qt6-base-private-dev
    qt6-declarative-dev qt6-declarative-private-dev
    qt6-wayland qt6-wayland-dev qt6-wayland-private-dev
    qt6-shadertools-dev libqt6svg6 qt6-svg-dev
    libudev-dev libdrm-dev libwayland-dev wayland-protocols
    libgbm-dev libegl-dev libvulkan-dev libjemalloc-dev libcli11-dev spirv-tools
  )
  local runtime_packages=()
  mapfile -t runtime_packages < <(distribution_runtime_packages)
  local packages=("${build_packages[@]}" "${runtime_packages[@]}")

  log "Installing Debian/Ubuntu build and runtime dependencies"
  run sudo apt-get update
  if quickshell_needs_build; then
    local protocols
    protocols="$(LC_ALL=C apt-cache policy wayland-protocols 2>/dev/null | sed -n 's/^  Candidate: //p')" || true
    [[ ! "$protocols" =~ ^[0-9] ]] || version_at_least "${protocols%%-*}" "1.45" \
      || die "wayland-protocols $protocols is too old to build Quickshell, which needs 1.45. On Debian 13 enable trixie-backports (https://backports.debian.org/Instructions/), run sudo apt install -t trixie-backports wayland-protocols, then this installer again"
  fi
  if ((DRY_RUN)); then
    run sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y "${packages[@]}"
    return
  fi

  local available=()
  local missing=()
  local new_build=()
  local new_runtime=()
  local package

  for package in "${build_packages[@]}"; do
    if is_package_available "$package"; then
      available+=("$package")
      if ! is_package_installed "$package"; then
        new_build+=("$package")
      fi
    else
      missing+=("$package")
    fi
  done

  for package in "${runtime_packages[@]}"; do
    if is_package_available "$package"; then
      available+=("$package")
      if ! is_package_installed "$package"; then
        new_runtime+=("$package")
      fi
    else
      missing+=("$package")
    fi
  done

  if ((${#available[@]} > 0)); then
    sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y "${available[@]}"
    ((${#new_build[@]} > 0)) && record_installed_packages "build" "${new_build[@]}"
    ((${#new_runtime[@]} > 0)) && record_installed_packages "runtime" "${new_runtime[@]}"
  fi

  ((${#missing[@]} == 0)) \
    || warn "packages unavailable in enabled apt repositories: ${missing[*]}"
}

dnf_install_dependencies() {
  local build_packages=(
    git gcc-c++ cmake ninja-build pkgconf-pkg-config
    qt6-qtbase-devel qt6-qtbase-private-devel
    qt6-qtdeclarative-devel qt6-qtwayland-devel
    qt6-qtshadertools-devel qt6-qtsvg-devel
    systemd-devel libdrm-devel wayland-devel wayland-protocols-devel
    mesa-libgbm-devel vulkan-headers jemalloc-devel cli11-devel spirv-tools-devel
  )
  local runtime_packages=()
  mapfile -t runtime_packages < <(distribution_runtime_packages)
  local packages=("${build_packages[@]}" "${runtime_packages[@]}")

  log "Installing Fedora/RHEL build and runtime dependencies"
  if ((DRY_RUN)); then
    run sudo dnf install -y "${packages[@]}"
    run sudo dnf -q -y mark user --skip-unavailable "${runtime_packages[@]}"
    return
  fi

  local available=()
  local missing=()
  local new_build=()
  local new_runtime=()
  local package

  for package in "${build_packages[@]}"; do
    if is_package_available "$package"; then
      available+=("$package")
      if ! is_package_installed "$package"; then
        new_build+=("$package")
      fi
    else
      missing+=("$package")
    fi
  done

  # Those that came in as dependencies become the user's below, until --uninstall marks them back.
  local dependencies marked=()
  dependencies=" $(auto_installed_packages | tr '\n' ' ') "
  for package in "${runtime_packages[@]}"; do
    if is_package_available "$package"; then
      available+=("$package")
      if ! is_package_installed "$package"; then
        new_runtime+=("$package")
      elif [[ "$dependencies" == *" $package "* ]]; then
        marked+=("$package")
      fi
    else
      missing+=("$package")
    fi
  done

  if ((${#available[@]} > 0)); then
    sudo dnf install -y "${available[@]}"
    # Naming them is not enough: dnf keeps those that came in as dependencies marked so, for autoremove.
    # dnf4 has no --skip-unavailable here, but marks what it was asked to install as the user's anyway.
    sudo dnf -q -y mark user --skip-unavailable "${runtime_packages[@]}" || true
    ((${#marked[@]} > 0)) && record_installed_packages "marked" "${marked[@]}"
    ((${#new_build[@]} > 0)) && record_installed_packages "build" "${new_build[@]}"
    ((${#new_runtime[@]} > 0)) && record_installed_packages "runtime" "${new_runtime[@]}"
  fi

  ((${#missing[@]} == 0)) \
    || warn "packages unavailable in enabled dnf repositories: ${missing[*]}"
}

zypper_install_dependencies() {
  local build_packages=(
    git gcc-c++ cmake ninja pkgconf-pkg-config
    qt6-base-devel qt6-declarative-devel qt6-wayland-devel
    qt6-quick-private-devel qt6-waylandclient-private-devel
    qt6-shadertools-devel qt6-svg-devel
    systemd-devel libdrm-devel wayland-devel wayland-protocols-devel
    libgbm-devel Mesa-libEGL-devel vulkan-headers jemalloc-devel cli11-devel spirv-tools-devel
  )
  local runtime_packages=()
  mapfile -t runtime_packages < <(distribution_runtime_packages)
  local packages=("${build_packages[@]}" "${runtime_packages[@]}")

  log "Installing openSUSE build and runtime dependencies"
  if ((DRY_RUN)); then
    run sudo zypper --non-interactive install --no-recommends "${packages[@]}"
    return
  fi

  # The checks below run as the user, whom zypper doesn't let fetch the repositories' package lists.
  sudo zypper --quiet --non-interactive refresh || true

  local available=()
  local missing=()
  local new_build=()
  local new_runtime=()
  local package

  for package in "${build_packages[@]}"; do
    if is_package_available "$package"; then
      available+=("$package")
      if ! is_package_installed "$package"; then
        new_build+=("$package")
      fi
    else
      missing+=("$package")
    fi
  done

  for package in "${runtime_packages[@]}"; do
    if is_package_available "$package"; then
      available+=("$package")
      if ! is_package_installed "$package"; then
        new_runtime+=("$package")
      fi
    else
      missing+=("$package")
    fi
  done

  if ((${#available[@]} > 0)); then
    sudo zypper --non-interactive install --no-recommends "${available[@]}"
    ((${#new_build[@]} > 0)) && record_installed_packages "build" "${new_build[@]}"
    ((${#new_runtime[@]} > 0)) && record_installed_packages "runtime" "${new_runtime[@]}"
  fi

  ((${#missing[@]} == 0)) \
    || warn "packages unavailable in enabled zypper repositories: ${missing[*]}"
}

install_dependencies() {
  ((INSTALL_DEPENDENCIES)) || {
    log "Skipping distribution dependency installation"
    return
  }

  case "$DISTRO_FAMILY" in
    apt)
      apt_install_dependencies
      ;;
    dnf)
      dnf_install_dependencies
      ;;
    zypper)
      zypper_install_dependencies
      ;;
    arch)
      pacman_install_dependencies
      ;;
    *)
      die "unsupported distribution '$ID'; install dependencies manually and rerun with --skip-deps"
      ;;
  esac
  # Again for a quickshell package this run installed (Arch).
  check_packaged_quickshell
}

qt_version() {
  local version=""
  if [[ -n "${FLOTSAM_INSTALLER_QT_VERSION:-}" ]]; then
    printf '%s\n' "$FLOTSAM_INSTALLER_QT_VERSION"
    return
  fi
  if command -v pkg-config >/dev/null 2>&1; then
    version="$(pkg-config --modversion Qt6Core 2>/dev/null || true)"
  fi
  if [[ -z "$version" ]] && command -v qtpaths6 >/dev/null 2>&1; then
    version="$(qtpaths6 --qt-version 2>/dev/null || true)"
  fi
  if [[ -z "$version" && -x /usr/lib/qt6/bin/qtpaths6 ]]; then
    version="$(/usr/lib/qt6/bin/qtpaths6 --qt-version 2>/dev/null || true)"
  fi
  printf '%s\n' "$version"
}

version_at_least() {
  local current="$1"
  local minimum="$2"
  [[ "$(printf '%s\n%s\n' "$minimum" "$current" | sort -V | head -n1)" == "$minimum" ]]
}

verify_build_tools() {
  local missing=()
  local command
  for command in cmake ninja git pkg-config; do
    command -v "$command" >/dev/null 2>&1 || missing+=("$command")
  done
  ((${#missing[@]} == 0)) || die "missing build tools: ${missing[*]}"

  local version
  version="$(qt_version)"
  [[ -n "$version" ]] || die "Qt 6 development files were not detected"
  version_at_least "$version" "6.6.0" \
    || die "Qt $version is too old; flotsam's pinned Quickshell requires Qt 6.6 or newer"
  log "Detected Qt $version"
}

installer_cache_dir() {
  printf '%s/flotsam-installer\n' "${XDG_CACHE_HOME:-$HOME/.cache}"
}

prepare_quickshell_source() {
  local source_dir="$1"
  if [[ -d "$source_dir/.git" ]]; then
    if ! run git -C "$source_dir" fetch --depth 1 origin "$QUICKSHELL_COMMIT"; then
      warn "cached Quickshell remote failed; switching to the official mirror"
      run git -C "$source_dir" remote set-url origin "$QUICKSHELL_MIRROR"
      run git -C "$source_dir" fetch --depth 1 origin "$QUICKSHELL_COMMIT"
    fi
  elif [[ -e "$source_dir" ]]; then
    die "$source_dir exists but is not a Quickshell git checkout"
  else
    mkdir -p "$(dirname "$source_dir")"
    run git init -q "$source_dir"
    run git -C "$source_dir" remote add origin "$QUICKSHELL_REPOSITORY"
    if ! run git -C "$source_dir" fetch --depth 1 origin "$QUICKSHELL_COMMIT"; then
      warn "primary Quickshell repository failed; trying the official mirror"
      run git -C "$source_dir" remote set-url origin "$QUICKSHELL_MIRROR"
      run git -C "$source_dir" fetch --depth 1 origin "$QUICKSHELL_COMMIT"
    fi
  fi
  run git -C "$source_dir" checkout --detach "$QUICKSHELL_COMMIT"

  if ((!DRY_RUN)); then
    local actual_commit
    actual_commit="$(git -C "$source_dir" rev-parse HEAD)"
    [[ "$actual_commit" == "$QUICKSHELL_COMMIT" ]] \
      || die "Quickshell checkout verification failed"
  fi
}

quickshell_is_packaged() {
  case "$DISTRO_FAMILY" in
    arch) pacman -Qo /usr/bin/quickshell ;;
    apt) dpkg-query -S /usr/bin/quickshell ;;
    dnf|zypper) rpm -qf /usr/bin/quickshell ;;
    *) return 1 ;;
  esac >/dev/null 2>&1
}

# Before Qt's development packages are installed its version is not known, and doesn't count.
quickshell_needs_build() {
  case "$QUICKSHELL_MODE" in
    skip) return 1 ;;
    force) return 0 ;;
  esac
  [[ -x /usr/bin/quickshell ]] || return 0
  [[ -r "$QUICKSHELL_BUILD_INFO" ]] || return 1
  ! quickshell_is_packaged || return 1
  local qt
  qt="$(qt_version)"
  ! grep -Fxq "commit=$QUICKSHELL_COMMIT" "$QUICKSHELL_BUILD_INFO" \
    || { [[ -n "$qt" ]] && ! grep -Fxq "qt=$qt" "$QUICKSHELL_BUILD_INFO"; }
}

build_quickshell() {
  if [[ "$QUICKSHELL_MODE" == "skip" ]]; then
    [[ -x /usr/bin/quickshell || $DRY_RUN -eq 1 ]] \
      || die "--skip-quickshell requires /usr/bin/quickshell"
    log "Using the existing /usr/bin/quickshell"
    return
  fi

  if ! quickshell_needs_build; then
    log "Using the existing /usr/bin/quickshell"
    /usr/bin/quickshell --version 2>/dev/null || true
    return
  fi
  [[ "$QUICKSHELL_MODE" == "force" || ! -x /usr/bin/quickshell ]] \
    || warn "the source-installed Quickshell is not $QUICKSHELL_VERSION or was built for another Qt; rebuilding it"

  local cache_dir source_dir build_dir
  cache_dir="$(installer_cache_dir)"
  source_dir="$cache_dir/quickshell-$QUICKSHELL_VERSION"
  build_dir="$source_dir/build-flotsam"

  log "Preparing pinned Quickshell $QUICKSHELL_VERSION ($QUICKSHELL_COMMIT)"
  if ((DRY_RUN)); then
    print_command git clone "$QUICKSHELL_REPOSITORY" "$source_dir"
  else
    prepare_quickshell_source "$source_dir"
  fi

  log "Building Quickshell"
  run cmake -GNinja -S "$source_dir" -B "$build_dir" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="$PREFIX" \
    -DDISTRIBUTOR="flotsam source installer" \
    -DCRASH_HANDLER=OFF \
    -DX11=OFF \
    -DSERVICE_PIPEWIRE=OFF \
    -DSERVICE_PAM=OFF \
    -DSERVICE_POLKIT=OFF
  run cmake --build "$build_dir" --parallel
  run sudo cmake --install "$build_dir"
  if ((!DRY_RUN)); then
    local build_info
    build_info="$(mktemp)"
    printf 'version=%s\ncommit=%s\nqt=%s\n' \
      "$QUICKSHELL_VERSION" "$QUICKSHELL_COMMIT" "$(qt_version)" > "$build_info"
    sudo install -d -m 0755 "$STATE_DIR"
    sudo install -m 0644 "$build_info" "$QUICKSHELL_BUILD_INFO"
    rm -f "$build_info"
    if [[ -f "$build_dir/install_manifest.txt" ]]; then
      sudo install -m 0644 "$build_dir/install_manifest.txt" "$QUICKSHELL_INSTALL_MANIFEST"
    fi
  else
    print_command sudo install -m 0644 quickshell-source-build.txt "$QUICKSHELL_BUILD_INFO"
  fi
  # More than 1 GB, and a later version or Qt compiles everything again anyway.
  run rm -rf -- "$build_dir"

  [[ -x /usr/bin/quickshell || $DRY_RUN -eq 1 ]] \
    || die "Quickshell installation did not create /usr/bin/quickshell"
}

# A package of the system that has replaced the Quickshell built here owns its files now.
forget_replaced_quickshell() {
  [[ -f "$QUICKSHELL_BUILD_INFO" || -f "$QUICKSHELL_INSTALL_MANIFEST" ]] || return 0
  quickshell_is_packaged || return 0
  log "A package of your system has replaced the Quickshell built here: leaving it alone"
  run sudo rm -f -- "$QUICKSHELL_BUILD_INFO" "$QUICKSHELL_INSTALL_MANIFEST"
}

# A Quickshell this installer did not build comes from a package, which it never replaces.
check_packaged_quickshell() {
  if [[ "$QUICKSHELL_MODE" == "force" ]]; then
    ! quickshell_is_packaged \
      || die "/usr/bin/quickshell belongs to a package of your system; remove that package first, then run this installer again with --force-build-quickshell"
    return 0
  fi
  [[ ! -r "$QUICKSHELL_BUILD_INFO" && ! -r "$OLD_STATE_DIR/quickshell-source-build.txt" ]] || return 0
  command -v quickshell >/dev/null 2>&1 || return 0
  local version
  version="$(quickshell --version 2>/dev/null | sed -nE 's/^[Qq]uickshell v?([0-9]+(\.[0-9]+)*).*/\1/p' | head -n1)" || true
  [[ -z "$version" ]] || version_at_least "$version" "0.3.0" \
    || die "Quickshell $version ($(command -v quickshell)) is older than 0.3.0; remove its package and run this installer again with --force-build-quickshell, it then builds Quickshell $QUICKSHELL_VERSION"
}

remove_manifest_files() {
  [[ -f "$INSTALL_MANIFEST" ]] || return 0

  log "Removing files from the previous source installation"
  local paths=()
  mapfile -t paths < "$INSTALL_MANIFEST"
  local index path
  for ((index=${#paths[@]} - 1; index >= 0; --index)); do
    path="${paths[index]}"
    [[ "$path" == /usr/* ]] || die "unsafe path in $INSTALL_MANIFEST: $path"
    run sudo rm -f -- "$path"
  done
}

remove_empty_directories() {
  local dir
  for dir in "$@"; do
    if [[ -d "$dir" ]]; then
      run sudo find "$dir" -depth -type d -empty -delete
    fi
  done
}

# Older versions made the charge-limit files writable for everyone with a tmpfiles rule;
# without the rule they stay so until the next boot.
reset_battery_permissions() {
  grep -Fqx /usr/lib/tmpfiles.d/tide-island-battery.conf "$1" 2>/dev/null || return 0
  local file
  for file in /sys/bus/platform/drivers/ideapad_acpi/VPC2004:00/conservation_mode \
      /sys/class/power_supply/BAT*/charge_control_end_threshold; do
    if [[ -f "$file" && "$(stat -c %a "$file")" == "666" ]]; then
      run sudo chmod 0644 "$file"
    fi
  done
}

remove_obsolete_manifest_files() {
  local previous_manifest="$1"
  local next_manifest="$2"
  [[ -f "$previous_manifest" ]] || return 0

  log "Removing obsolete files from the previous version"
  local path
  # CMake's manifest has no newline after its last line.
  while IFS= read -r path || [[ -n "$path" ]]; do
    [[ -n "$path" ]] || continue
    [[ "$path" == /usr/* ]] || die "unsafe path in previous install manifest: $path"
    grep -Fqx -- "$path" "$next_manifest" || run sudo rm -f -- "$path"
  done < "$previous_manifest"
}

# A build folder that CMake configured for another path, as after moving or renaming the clone, can't be used again.
remove_build_dir_of_another_clone() {
  local build_dir="$1" source_dir="$2" configured_for
  [[ -f "$build_dir/CMakeCache.txt" ]] || return 0
  configured_for="$(sed -n 's/^CMAKE_HOME_DIRECTORY:INTERNAL=//p' "$build_dir/CMakeCache.txt")"
  [[ -z "$configured_for" || "$configured_for" == "$source_dir" ]] && return 0
  log "Removing the build folder $build_dir: it was configured for $configured_for"
  run rm -rf -- "$build_dir"
}

build_flotsam() {
  local root cache_dir build_dir
  root="$(repo_root)"
  cache_dir="$(installer_cache_dir)"
  build_dir="$root/build-release-installer"
  mkdir -p "$cache_dir"
  remove_build_dir_of_another_clone "$build_dir" "$root"

  log "Configuring flotsam"
  run cmake -U CMAKE_INSTALL_LIBDIR -GNinja -S "$root" -B "$build_dir" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="$PREFIX" \
    -DBUILD_TESTING=OFF
  run cmake --build "$build_dir" --parallel

  if systemctl --user is-active --quiet flotsam.service 2>/dev/null; then
    SERVICE_WAS_ACTIVE=1
    run systemctl --user stop flotsam.service
  fi
  stop_started_island flotsam flotsam

  local previous_manifest="$cache_dir/previous-install-manifest.txt"
  if [[ -r "$INSTALL_MANIFEST" ]]; then
    cp "$INSTALL_MANIFEST" "$previous_manifest"
  else
    : > "$previous_manifest"
  fi

  log "Installing flotsam to /usr"
  run sudo cmake --install "$build_dir"
  if ((!DRY_RUN)); then
    remove_obsolete_manifest_files "$previous_manifest" "$build_dir/install_manifest.txt"
    # Earlier versions installed the icon font here.
    remove_empty_directories "$PREFIX/share/fonts/flotsam"
  fi
  run sudo install -d -m 0755 "$STATE_DIR"
  run sudo install -m 0644 "$build_dir/install_manifest.txt" "$INSTALL_MANIFEST"
}

# Tide Island's service, enabled by a link in the user's systemd folder. systemd may not know
# the unit itself: releases 1.0.23 and 1.0.24 put it where it does not look.
old_unit_enabled() {
  compgen -G "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/*.wants/tide-island.service" >/dev/null \
    || compgen -G "$HOME/.config/systemd/user/*.wants/tide-island.service" >/dev/null
}

# Only the user manager can stop and disable Tide Island's service.
check_old_service() {
  ((FROM_OLD)) || return 0
  old_unit_enabled || return 0
  if ! command -v systemctl >/dev/null 2>&1 || ! systemctl --user show-environment >/dev/null 2>&1; then
    die "Tide Island's user service is enabled, but the systemd user manager can't be reached; run the installer from your desktop session"
  fi
}

# Tide Island's records become flotsam's, so its Quickshell build is still rebuilt and removed as
# the installer's own, and the packages it installed are still removed with flotsam.
adopt_old_state() {
  ((FROM_OLD)) || return 0
  run sudo install -d -m 0755 "$STATE_DIR"
  local name lists
  for name in quickshell-source-build.txt quickshell-install-manifest.txt; do
    if [[ -f "$OLD_STATE_DIR/$name" && ! -e "$STATE_DIR/$name" ]]; then
      run sudo cp -- "$OLD_STATE_DIR/$name" "$STATE_DIR/$name"
    fi
  done
  for name in installed-build-deps.txt installed-runtime-deps.txt; do
    [[ -f "$OLD_STATE_DIR/$name" ]] || continue
    lists=("$OLD_STATE_DIR/$name")
    [[ ! -f "$STATE_DIR/$name" ]] || lists+=("$STATE_DIR/$name")
    run sudo sort -u -o "$STATE_DIR/$name" -- "${lists[@]}"
  done
}

# stop_started_island <folder> <name>: stops an island that the service did not start.
stop_started_island() {
  if ((DRY_RUN)); then
    print_command quickshell kill --any-display -p "$PREFIX/share/$1"
  elif quickshell kill --any-display -p "$PREFIX/share/$1" >/dev/null 2>&1; then
    STOPPED_ISLAND="$2"
  fi
}

# Only once the new files are installed, and flotsam's service is enabled before Tide Island's is
# disabled, so a failure before leaves the old island as it was. configure_service starts it.
stop_old_island() {
  ((FROM_OLD)) || return 0
  log "Stopping Tide Island"
  if command -v systemctl >/dev/null 2>&1 && systemctl --user show-environment >/dev/null 2>&1; then
    local active=0
    if old_unit_enabled || systemctl --user is-enabled --quiet tide-island.service 2>/dev/null; then
      OLD_SERVICE_ENABLED=1
    fi
    if systemctl --user is-active --quiet tide-island.service 2>/dev/null; then
      active=1
    fi
    run systemctl --user daemon-reload
    if ((OLD_SERVICE_ENABLED && ENABLE_SERVICE && !UNINSTALL)); then
      run systemctl --user enable flotsam.service
    fi
    # Fails for a unit systemd does not know, which it still removes the links of.
    run systemctl --user disable --now tide-island.service || true
    ((!active || UNINSTALL)) || SERVICE_WAS_ACTIVE=1
    run systemctl --user daemon-reload
  fi
  stop_started_island tide-island "Tide Island"
}

remove_old_install() {
  ((FROM_OLD)) || return 0
  log "Removing Tide Island"
  local next_manifest="$INSTALL_MANIFEST"
  [[ -f "$next_manifest" ]] || next_manifest=/dev/null
  remove_obsolete_manifest_files "$OLD_INSTALL_MANIFEST" "$next_manifest"
  run sudo rm -f -- "$PREFIX/bin/tide-island-lock" "$PREFIX/share/applications/tide-island-lock.desktop"
  remove_empty_directories "$PREFIX/share/tide-island" "$PREFIX/share/fonts/tide-island" "$PREFIX/libexec/tide-island" \
    "$PREFIX"/lib{*,/*}/qt6/qml/{IslandBackend,TideIsland}
  reset_battery_permissions "$OLD_INSTALL_MANIFEST"
  run sudo rm -rf -- "$OLD_STATE_DIR"
  run rm -rf -- "${XDG_CACHE_HOME:-$HOME/.cache}/tide-island-installer" "${XDG_CACHE_HOME:-$HOME/.cache}/tide-island"
}

# Upstream's Tide Island package runs its own island next to flotsam's.
check_old_package() {
  local name
  for name in tide-island tide-island-extended; do
    if is_package_installed "$name"; then
      OLD_PACKAGE="$name"
      warn "the $name package is installed: its island would run next to flotsam's; remove it, or its autostart"
    fi
  done
}

print_old_name_hints() {
  ((FROM_OLD)) || [[ -n "$OLD_PACKAGE" ]] || return 0
  local config="${XDG_CONFIG_HOME:-$HOME/.config}" lines
  config="${config%/}"
  [[ -z "$OLD_PACKAGE" ]] \
    || warn "the $OLD_PACKAGE package is still installed: its island runs next to flotsam's; remove it, or its autostart"
  if [[ "$STOPPED_ISLAND" == "Tide Island" ]] && ((!FLOTSAM_STARTED)); then
    printf 'The line in your autostart that starts tide-island must change to flotsam (see below).\n'
  fi
  printf '\nTide Island is now flotsam. Change these by hand:\n'
  printf '  quickshell ipc -p /usr/share/tide-island call tide X  is now  flotsam X\n'
  printf '  tide-island  is now  flotsam\n'
  # Not in Tide Island's settings and their backup copies, but in tide-island-scripts and the like.
  # Never the stored sudo password's line.
  lines="$(find -L "$config" -maxdepth 3 \( -path "$config/systemd" -o -path "$config/tide-island" \
    -o -path "$config/tide-island[.~]*" -o -path "$config/tide-island[-_]bak*" -o -path "$config/tide-island[-_]backup*" \
    -o -path "$config/tide-island[-_]old*" \) -prune \
    -o -type f -size -256k -print0 2>/dev/null | xargs -0 -r grep -nIHF -- tide-island 2>/dev/null \
    | grep -vF tlpSudoPassword)" || true
  [[ -z "$lines" ]] || printf 'Lines that still say tide-island:\n%s\n' "$lines"
}

manager_has_display() {
  systemctl --user show-environment | grep '^WAYLAND_DISPLAY=' >/dev/null
}

# Started, or START_NOTE says why not: without a display in systemd the launcher fails, and desktops
# that have their own panel skip the service.
start_service() {
  # An island that kept crashing until now has used up its StartLimitBurst.
  run systemctl --user reset-failed flotsam.service 2>/dev/null || true
  run systemctl --user "$@" flotsam.service
  local display=0
  ! manager_has_display || display=1
  # Without a display it may not have failed yet.
  if ((DRY_RUN)) || { ((display)) && systemctl --user is-active --quiet flotsam.service; }; then
    FLOTSAM_STARTED=1
  elif on_gnome; then
    START_NOTE="flotsam.service did not start: flotsam can't run on GNOME"
  elif ((display)); then
    START_NOTE="flotsam.service did not start; desktops with their own panel skip it (ExecCondition). Start flotsam yourself, or run systemctl --user edit flotsam.service and add the two lines [Service] and ExecCondition="
  elif [[ -n "$LOGIN_NOTE" ]]; then
    :
  elif [[ -n "${WAYLAND_DISPLAY:-}" ]]; then
    START_NOTE="flotsam.service can't start here, because your compositor doesn't pass WAYLAND_DISPLAY to systemd. Start flotsam from the compositor's autostart instead"
  else
    START_NOTE="flotsam starts the next time you log in to your desktop. If it doesn't, start flotsam from your compositor's autostart"
  fi
}

configure_service() {
  if ((ENABLE_SERVICE == 0)); then
    log "Skipping systemd user service setup"
    if ((SERVICE_WAS_ACTIVE)); then
      start_service start
      SERVICE_WAS_ACTIVE=0
    fi
    return
  fi

  if ! command -v systemctl >/dev/null 2>&1; then
    START_NOTE="Start flotsam with: flotsam (systemctl was not found)"
    return
  fi
  if ! systemctl --user show-environment >/dev/null 2>&1; then
    START_NOTE="Start flotsam with: flotsam (a systemd user session is not available)"
    return
  fi

  # Plain sway, for one, never starts graphical-session.target, which starts the service at login.
  if [[ -n "${WAYLAND_DISPLAY:-}" ]] && ! on_gnome && ! systemctl --user is-active --quiet graphical-session.target; then
    LOGIN_NOTE="Your compositor doesn't start graphical-session.target, so the service won't start flotsam when you log in. Start flotsam from the compositor's autostart, in sway's config with the line: exec flotsam"
  fi

  run systemctl --user daemon-reload
  # Already enabled if Tide Island's service was.
  if ((FROM_OLD)); then
    if ((!OLD_SERVICE_ENABLED)) && ! systemctl --user is-enabled --quiet flotsam.service 2>/dev/null; then
      SERVICE_NOTE="The flotsam user service stays disabled, as Tide Island's was; enable it with: systemctl --user enable --now flotsam.service"
    fi
    if ((SERVICE_WAS_ACTIVE)); then
      start_service start
      SERVICE_WAS_ACTIVE=0
    fi
    return
  fi
  if ((PREVIOUS_INSTALL)) && ! systemctl --user is-enabled --quiet flotsam.service 2>/dev/null; then
    SERVICE_NOTE="The flotsam user service stays disabled; enable it with: systemctl --user enable --now flotsam.service"
    if ((SERVICE_WAS_ACTIVE)); then
      start_service start
      SERVICE_WAS_ACTIVE=0
    fi
    return
  fi
  # Over SSH or from a TTY the launcher would fail until the start limit, which holds at the next login.
  if manager_has_display; then
    log "Enabling and starting the flotsam user service"
    start_service enable --now
  else
    log "Enabling the flotsam user service"
    start_service enable
  fi
  SERVICE_WAS_ACTIVE=0
}

check_tool() {
  local cmd="$1"
  local pkg="$2"
  local desc="$3"
  local mandatory="${4:-0}"

  if command -v "$cmd" >/dev/null 2>&1; then
    printf '  [✓] %-22s - %s\n' "$cmd" "$desc"
  else
    if ((mandatory)); then
      printf '  [✗] %-22s - %s (MISSING - Required! Install: %s)\n' "$cmd" "$desc" "$pkg"
    else
      printf '  [ ] %-22s - %s (Optional, package: %s)\n' "$cmd" "$desc" "$pkg"
    fi
  fi
}

check_feature() {
  local cmd="$1"
  local pkg="$2"
  local desc="$3"

  if command -v "$cmd" >/dev/null 2>&1; then
    printf '  [✓] %-22s - %s\n' "$cmd" "$desc"
  else
    printf '  [ ] %-22s - %s (Optional, package: %s)\n' "$cmd" "$desc" "$pkg"
    missing_optional+=("$pkg")
  fi
}

# Like the island: power-profiles-daemon or tuned-ppd running or startable on the system bus, else TLP.
check_power_profile() {
  local names
  names="$(for method in ListNames ListActivatableNames; do
    dbus-send --system --print-reply --dest=org.freedesktop.DBus /org/freedesktop/DBus \
      "org.freedesktop.DBus.$method" 2>/dev/null || true
  done)"
  if grep -Eq '"(org\.freedesktop\.UPower|net\.hadess)\.PowerProfiles"' <<< "$names"; then
    printf '  [✓] %-22s - %s\n' "power profiles" "Power profile management & battery conservation"
  elif command -v tlp >/dev/null 2>&1; then
    printf '  [✓] %-22s - %s\n' "tlp" "Power profile management & battery conservation"
  else
    printf '  [ ] %-22s - %s (Optional, package: power-profiles-daemon or tuned-ppd)\n' "power profiles" "Power profile management"
    missing_optional+=("power-profiles-daemon")
  fi
}

check_timer_sound() {
  if [[ -e "${FLOTSAM_INSTALLER_SOUNDS:-/usr/share/sounds}/freedesktop/stereo/alarm-clock-elapsed.oga" ]]; then
    printf '  [✓] %-22s - %s\n' "alarm sound" "Sound of the timer"
  else
    printf '  [ ] %-22s - %s (Optional, package: sound-theme-freedesktop)\n' "alarm sound" "Sound of the timer"
    missing_optional+=("sound-theme-freedesktop")
  fi
}

# Any of the three that Lock looks for.
check_locker() {
  local locker=gtklock candidate
  [[ "$DISTRO_FAMILY" != dnf ]] || locker=swaylock # Fedora has no gtklock.
  for candidate in gtklock swaylock hyprlock; do
    if command -v "$candidate" >/dev/null 2>&1; then
      locker="$candidate"
      break
    fi
  done
  check_feature "$locker" "$locker" "Screen locker for Lock in the power menu (or set another one in the settings)"
}

check_notification_daemon() {
  local pid name
  [[ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ]] || return 0
  pid="$(dbus-send --session --print-reply --dest=org.freedesktop.DBus /org/freedesktop/DBus \
    org.freedesktop.DBus.GetConnectionUnixProcessID string:org.freedesktop.Notifications 2>/dev/null \
    | sed -n 's/^ *uint32 //p')" || return 0
  name="$(cat "/proc/$pid/comm" 2>/dev/null)" || return 0
  [[ "$name" != quickshell && "$name" != qs ]] || return 0
  printf "  [ ] %-22s - Notifications go to %s, not to flotsam. When it ends, flotsam takes over.\n" "notifications" "$name"
}

check_dependencies() {
  log "flotsam Dependency Status"

  # rfkill and tlp are here on Debian and openSUSE, where the launcher looks too.
  local PATH="$PATH:${FLOTSAM_INSTALLER_SBIN-/usr/sbin}"
  local missing_optional=() pkexec_package=polkit rfkill_package=util-linux nmcli_package=NetworkManager
  local pw_play_package=pipewire-utils pw_mon_package=pipewire-utils
  # Debian and openSUSE ship pkexec on its own, Debian also rfkill.
  [[ "$DISTRO_FAMILY" != apt && "$DISTRO_FAMILY" != zypper ]] || pkexec_package=pkexec
  [[ "$DISTRO_FAMILY" != apt ]] || rfkill_package=rfkill nmcli_package=network-manager
  [[ "$DISTRO_FAMILY" != arch ]] || nmcli_package=networkmanager pw_play_package=pipewire-audio pw_mon_package=pipewire
  [[ "$DISTRO_FAMILY" != apt ]] || pw_play_package=pipewire-bin pw_mon_package=pipewire-bin
  [[ "$DISTRO_FAMILY" != zypper ]] || pw_play_package=pipewire-tools pw_mon_package=pipewire-tools

  printf '\nCore Runtime Dependencies (Mandatory):\n'
  check_tool "quickshell" "quickshell" "Wayland desktop shell runtime host" 1
  check_tool "dbus-monitor" "dbus" "Screen-share indicator (ScreenCast portal)" 1
  check_tool "wpctl" "wireplumber" "PipeWire session manager & audio device control" 1
  check_tool "pactl" "libpulse / pulseaudio-utils" "PulseAudio / PipeWire event subscriber & volume mixer" 1
  check_tool "wl-copy" "wl-clipboard" "Wayland clipboard copy command" 1
  check_tool "wl-paste" "wl-clipboard" "Wayland clipboard paste command" 1

  printf '\nFeature-Specific Dependencies (Optional):\n'
  check_feature "cliphist" "cliphist" "Clipboard history"
  check_feature "cava" "cava" "Audio visualizer bars next to the playing track"
  check_feature "fuser" "psmisc" "Camera & video device privacy tracking (/dev/video*)"
  check_feature "pw-mon" "$pw_mon_package" "Signs for the microphone, the camera and screen sharing at once"
  check_feature "pw-play" "$pw_play_package" "Sound of the timer"
  check_timer_sound
  check_feature "wf-recorder" "wf-recorder" "Screen recorder"
  check_feature "systemd-run" "systemd" "Runs launched apps and lockers outside the shell's service"
  check_feature "xdg-open" "xdg-utils" "Opens files, folders and notification links"
  check_locker
  check_feature "brightnessctl" "brightnessctl" "Backlight brightness adjustment"
  check_power_profile
  check_feature "bluetoothctl" "bluez" "Bluetooth device pairing & control"
  check_feature "rfkill" "$rfkill_package" "Turns Bluetooth on when it is rfkill soft-blocked"
  check_feature "nmcli" "$nmcli_package" "Wi-Fi scanning & connection manager"
  check_feature "pkexec" "$pkexec_package" "Privileged elevation (battery limit, TLP modes)"
  check_notification_daemon

  # One name the package manager doesn't know would fail the whole command.
  local package available=() unavailable=()
  for package in "${missing_optional[@]}"; do
    [[ " ${available[*]} ${unavailable[*]} " != *" $package "* ]] || continue
    if is_package_available "$package"; then
      available+=("$package")
    else
      unavailable+=("$package")
    fi
  done

  if ((${#available[@]} > 0)); then
    printf '\nOptional packages can be installed to unlock full features:\n'
    case "$DISTRO_FAMILY" in
      arch)
        printf '  sudo pacman -S --needed %s\n' "${available[*]}"
        ;;
      apt)
        printf '  sudo apt-get install -y %s\n' "${available[*]}"
        ;;
      dnf)
        printf '  sudo dnf install -y %s\n' "${available[*]}"
        ;;
      zypper)
        printf '  sudo zypper install %s\n' "${available[*]}"
        ;;
      *)
        printf '  Packages: %s\n' "${available[*]}"
        ;;
    esac
  fi
  if ((${#unavailable[@]} > 0)); then
    printf "\nYour package manager didn't find: %s. Your distribution may not package them, or its package lists are old.\n" \
      "${unavailable[*]}"
  fi
  if ((${#missing_optional[@]} == 0)); then
    printf '\nAll core and optional dependencies are satisfied! flotsam is fully featured.\n'
  fi
}

clean_installer_directories() {
  local cache_dir
  cache_dir="$(installer_cache_dir)"
  if [[ -d "$cache_dir" ]]; then
    log "Removing installer cache ($cache_dir)"
    run rm -rf -- "$cache_dir"
  fi

  local root
  root="$(repo_root)"
  if [[ -d "$root/build-release-installer" ]]; then
    log "Removing build directory ($root/build-release-installer)"
    run rm -rf -- "$root/build-release-installer"
  fi

  local app_cache="${XDG_CACHE_HOME:-$HOME/.cache}/flotsam"
  if [[ -d "$app_cache" ]]; then
    log "Removing runtime cache ($app_cache)"
    run rm -rf -- "$app_cache"
  fi
}

# print_leftover_packages <library>...: how to remove what --remove-deps leaves.
print_leftover_packages() {
  local remove autoremove
  # shellcheck disable=SC2016 # The user's shell expands them.
  case "$DISTRO_FAMILY" in
    arch) remove="pacman -Rsu" autoremove='pacman -Rns $(pacman -Qdtq)' ;;
    apt) remove="apt remove" autoremove="apt autoremove" ;;
    dnf) remove="dnf remove" autoremove="dnf autoremove" ;;
    zypper) remove="zypper remove --clean-deps" autoremove="zypper remove --clean-deps \$(zypper packages --unneeded | awk -F'|' '/^i/ {print \$3}')" ;;
    *) return 0 ;;
  esac
  printf '\nStill installed: what came with these packages%s.\n' "${1:+, and libraries that programs you built yourself may need}"
  printf 'To remove that too (look at the list before you agree):\n'
  (($# == 0)) || printf '  sudo %s %s\n' "$remove" "$*"
  printf '  sudo %s\n' "$autoremove"
}

uninstall_flotsam() {
  require_regular_user
  sudo_init
  # Also with only the records left of what an earlier uninstall kept: packages or a built Quickshell.
  [[ -f "$INSTALL_MANIFEST" || -f "$INSTALLED_BUILD_DEPS" || -f "$INSTALLED_RUNTIME_DEPS" \
    || -f "$QUICKSHELL_INSTALL_MANIFEST" || $FROM_OLD -eq 1 || $DRY_RUN -eq 1 ]] \
    || die "no source installation manifest was found at $INSTALL_MANIFEST"

  adopt_old_state
  forget_replaced_quickshell
  stop_old_island
  # Nothing to start again after an error.
  SERVICE_WAS_ACTIVE=0
  remove_old_install
  if command -v systemctl >/dev/null 2>&1; then
    log "Stopping and disabling flotsam user service"
    run systemctl --user disable --now flotsam.service || true
  fi
  stop_started_island flotsam flotsam
  remove_manifest_files
  remove_empty_directories "$PREFIX/share/flotsam" "$PREFIX/share/fonts/flotsam" "$PREFIX/share/licenses/flotsam" \
    "$PREFIX/libexec/flotsam" "$PREFIX"/lib{*,/*}/flotsam
  run sudo rm -f -- "$INSTALL_MANIFEST"

  if [[ -f "$QUICKSHELL_INSTALL_MANIFEST" ]] && ! quickshell_is_packaged; then
    local remove_qs=0
    if ((REMOVE_DEPS)); then
      remove_qs=1
    elif [[ -t 0 && ASSUME_YES -eq 0 ]]; then
      printf 'Quickshell was built and installed from source by flotsam. Uninstall Quickshell? [y/N] '
      local answer
      read -r answer
      [[ "$answer" == "y" || "$answer" == "Y" ]] && remove_qs=1
    fi
    if ((remove_qs)); then
      log "Uninstalling source-built Quickshell"
      local qs_paths=()
      mapfile -t qs_paths < "$QUICKSHELL_INSTALL_MANIFEST"
      local i
      for ((i=${#qs_paths[@]} - 1; i >= 0; --i)); do
        local p="${qs_paths[i]}"
        [[ "$p" == /usr/* ]] && run sudo rm -f -- "$p"
      done
      # Its short name, a link that CMake doesn't list.
      run sudo rm -f -- /usr/bin/qs
      run sudo rm -f -- "$QUICKSHELL_INSTALL_MANIFEST" "$QUICKSHELL_BUILD_INFO"
    fi
  fi

  if [[ -f "$USER_MARKED_DEPS" ]]; then
    local marked=()
    mapfile -t marked < <(still_installed "$USER_MARKED_DEPS" :)
    # As before the install, so that autoremove takes them once nothing needs them. dnf4 calls it remove.
    ((${#marked[@]} == 0)) || run sudo dnf -q -y mark dependency "${marked[@]}" 2>/dev/null \
      || run sudo dnf -q -y mark remove "${marked[@]}" || true
    run sudo rm -f -- "$USER_MARKED_DEPS"
  fi

  local build_pkgs=() runtime_pkgs=()
  if [[ -f "$INSTALLED_BUILD_DEPS" ]]; then
    mapfile -t build_pkgs < <(still_installed "$INSTALLED_BUILD_DEPS" distribution_runtime_packages)
    if ((${#build_pkgs[@]} > 0)); then
      local remove_b=0
      if ((REMOVE_DEPS)); then
        remove_b=1
      elif [[ -t 0 && ASSUME_YES -eq 0 ]]; then
        printf 'Uninstall build dependencies installed by flotsam (%s)? [y/N] ' "${build_pkgs[*]}"
        local answer
        read -r answer
        [[ "$answer" == "y" || "$answer" == "Y" ]] && remove_b=1
      fi
      if ((remove_b)); then
        log "Uninstalling build dependencies"
        local removable=()
        mapfile -t removable < <(packages_nothing_else_needs "${build_pkgs[@]}")
        remove_distribution_packages "${removable[@]}"
      else
        log "Left installed (installed to build flotsam): ${build_pkgs[*]}"
      fi
    fi
  fi

  if [[ -f "$INSTALLED_RUNTIME_DEPS" ]]; then
    # Not the libraries (Tide Island recorded them too): programs no package manager knows may need them.
    mapfile -t runtime_pkgs < <(still_installed "$INSTALLED_RUNTIME_DEPS" distribution_runtime_libraries)
    if ((${#runtime_pkgs[@]} > 0)); then
      if ((REMOVE_DEPS)); then
        log "Uninstalling core runtime dependencies"
        local removable=()
        mapfile -t removable < <(packages_nothing_else_needs "${runtime_pkgs[@]}")
        remove_distribution_packages "${removable[@]}"
      else
        log "Left installed, other programs may use them (installed for flotsam): ${runtime_pkgs[*]}"
      fi
    fi
  fi

  clean_installer_directories

  local libraries=() named=() library
  mapfile -t libraries < <(still_installed "$INSTALLED_RUNTIME_DEPS" : | grep -xF -f <(distribution_runtime_libraries) || true)
  # Named only where that takes along no program the user installed.
  ((!REMOVE_DEPS || ${#libraries[@]} == 0)) || mapfile -t named < <(packages_nothing_else_needs "${libraries[@]}")
  # What is still installed stays in the records, also after a removal that failed.
  mapfile -t build_pkgs < <(still_installed "$INSTALLED_BUILD_DEPS" distribution_runtime_packages)
  mapfile -t runtime_pkgs < <(still_installed "$INSTALLED_RUNTIME_DEPS" distribution_runtime_libraries)
  # For a later --remove-deps, which names them.
  for library in "${libraries[@]}"; do
    [[ " ${named[*]} " == *" $library "* ]] || runtime_pkgs+=("$library")
  done
  # Quickshell's records stay with a kept Quickshell build.
  run sudo rm -f -- "$STATE_DIR"/install*.txt 2>/dev/null || true
  record_installed_packages build "${build_pkgs[@]}"
  record_installed_packages runtime "${runtime_pkgs[@]}"
  run sudo rmdir --ignore-fail-on-non-empty "$STATE_DIR" 2>/dev/null || true
  command -v systemctl >/dev/null 2>&1 && run systemctl --user daemon-reload || true
  log "flotsam uninstallation complete."
  printf 'Note: Your user configuration in %s has been preserved.\n' "${XDG_CONFIG_HOME:-$HOME/.config}/flotsam"
  ((!REMOVE_DEPS)) || print_leftover_packages "${named[@]}"
}

main() {
  parse_args "$@"
  load_os_release

  if ((CHECK_DEPS)); then
    check_dependencies
    return 0
  fi

  [[ ! -f "$OLD_INSTALL_MANIFEST" ]] || FROM_OLD=1
  check_old_service

  if ((UNINSTALL)); then
    uninstall_flotsam
    return
  fi

  check_supported_system
  require_regular_user
  package_install_conflict
  check_old_package
  check_packaged_quickshell
  confirm
  sudo_init
  adopt_old_state
  forget_replaced_quickshell
  install_dependencies
  # A dry run doesn't install the packages that bring them.
  ((DRY_RUN && INSTALL_DEPENDENCIES)) || verify_build_tools
  build_quickshell
  [[ ! -f "$INSTALL_MANIFEST" ]] || PREVIOUS_INSTALL=1
  build_flotsam
  stop_old_island
  configure_service
  remove_old_install
  clean_build_dependencies
  run /usr/bin/quickshell --version || die "the installed Quickshell does not start (see above)"
  check_dependencies
  SERVICE_WAS_ACTIVE=0

  log "flotsam installation completed"
  printf '  Config app: /usr/bin/flotsam-settings\n'
  printf '  Logs:       journalctl --user -u flotsam -f\n'
  printf '  Uninstall:  ./%s --uninstall\n' "$SCRIPT_NAME"
  print_start_hint
  print_old_name_hints
}

# The tests source this file for its functions.
[[ "${BASH_SOURCE[0]}" != "$0" ]] || main "$@"
