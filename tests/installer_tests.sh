#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." >/dev/null 2>&1 && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
FAKE_BIN="$TMP_DIR/bin"
mkdir "$FAKE_BIN"
export FLOTSAM_INSTALLER_OSTREE_MARKER="$TMP_DIR/ostree-booted"

# fake <command> [script]: a command in FAKE_BIN that runs the script (default: succeed).
fake() {
  printf '#!/bin/sh\n%s\n' "${2:-exit 0}" > "$FAKE_BIN/$1"
  chmod +x "$FAKE_BIN/$1"
}

# The installer's state, cache and Quickshell are fakes, not this machine's.
export FLOTSAM_INSTALLER_STATE_DIR="$TMP_DIR/state"
export FLOTSAM_INSTALLER_OLD_STATE_DIR="$TMP_DIR/old-state"
export XDG_CACHE_HOME="$TMP_DIR/cache"
export FLOTSAM_INSTALLER_SBIN="$TMP_DIR/sbin"
export PATH="$FAKE_BIN:$PATH"
fake quickshell 'echo "Quickshell 0.3.2 (revision 4f508be5, distributed by Arch Linux)"'
fake apt-cache "printf 'qt6-base-dev:\n  Installed: (none)\n  Candidate: 6.8.2+dfsg-9\n'"
# Their real searches take seconds.
fake dnf
fake zypper

# The output must not contain the text.
refute() {
  if grep -Fq -- "$1" <<< "$2"; then
    printf 'Unexpected "%s" in the installer output.\n' "$1" >&2
    exit 1
  fi
}

# A PATH with the commands of this one, but not the named ones.
path_without() {
  local dir="$TMP_DIR/without-$*" entries entry tool
  mkdir -p "$dir"
  IFS=: read -ra entries <<< "$PATH"
  for entry in "${entries[@]}"; do
    for tool in "$entry"/*; do
      if [[ -x "$tool" && " $* " != *" ${tool##*/} "* && ! -e "$dir/${tool##*/}" ]]; then
        ln -s "$tool" "$dir/"
      fi
    done
  done
  printf '%s\n' "$dir"
}

write_os_release() {
  local name="$1"
  local id="$2"
  local id_like="$3"
  cat > "$TMP_DIR/$name" <<EOF
ID=$id
ID_LIKE="$id_like"
VERSION_ID=testing
EOF
}

run_case() {
  local name="$1"
  local expected="$2"
  local dbus_package="$3"
  shift 3
  local output
  output="$(
    FLOTSAM_INSTALLER_OS_RELEASE="$TMP_DIR/$name" \
      FLOTSAM_INSTALLER_QT_VERSION="6.8.0" \
      "$ROOT/install.sh" \
        --dry-run \
        --force-build-quickshell \
        --no-service \
        --force \
        --yes
  )"
  grep -Fq -- "$expected" <<< "$output"
  grep -Fq -- "$ROOT" <<< "$output"
  grep -Fq -- "4f508be500dea6e5732cc3d50382a0048b17e7b1" <<< "$output"
  grep -Fq -- "-DCMAKE_INSTALL_PREFIX=/usr" <<< "$output"
  grep -Fq -- "-DBUILD_TESTING=OFF" <<< "$output"
  refute "ctest" "$output"
  refute "power-profiles-daemon" "$(grep -F -- "  + " <<< "$output")"
  refute "zenity" "$output"
  grep -Fq -- "$dbus_package" <<< "$output"
  local package
  for package in "$@"; do
    grep -Fq -- "$package" <<< "$output"
  done
  grep -Fq -- "+ /usr/bin/quickshell --version" <<< "$output"
}

run_failure_case() {
  local name="$1"
  local qt_version="$2"
  local expected="$3"
  shift 3
  local output
  if output="$(
    FLOTSAM_INSTALLER_OS_RELEASE="$TMP_DIR/$name" \
      FLOTSAM_INSTALLER_QT_VERSION="$qt_version" \
      "$ROOT/install.sh" --dry-run --yes "$@" 2>&1
  )"; then
    printf 'Expected installer failure for %s, but it succeeded.\n' "$name" >&2
    exit 1
  fi
  grep -Fq -- "$expected" <<< "$output"
  refute "  + " "$output"
}

bash -n "$ROOT/install.sh"
"$ROOT/install.sh" --help >/dev/null

write_os_release ubuntu ubuntu debian
write_os_release fedora fedora "rhel fedora"
write_os_release opensuse opensuse-tumbleweed suse
write_os_release arch arch arch
write_os_release unknown void ""

# No package owns a Quickshell that this machine has.
for manager in rpm pacman dpkg-query; do fake "$manager" 'exit 1'; done
run_case ubuntu "apt-get install" " dbus " " libjemalloc2 " " libegl-dev "
# A dry run doesn't need the build tools that the install would bring.
FLOTSAM_INSTALLER_OS_RELEASE="$TMP_DIR/fedora" PATH="$(path_without cmake ninja pkg-config qtpaths6)" \
  "$ROOT/install.sh" --dry-run --yes --force --no-service > /dev/null
run_case fedora "sudo dnf install" " dbus-daemon " " cli11-devel " " jemalloc " "dnf -q -y mark user"
run_case opensuse "sudo zypper --non-interactive install" " dbus-1 " " libjemalloc2 " " pkgconf-pkg-config " \
  " qt6-quick-private-devel " " qt6-waylandclient-private-devel " " libgbm-devel " " Mesa-libEGL-devel " " jemalloc-devel "
run_case arch "sudo pacman -S --needed" " wireplumber " " cli11 " " jemalloc "
rm "$FAKE_BIN/rpm" "$FAKE_BIN/pacman" "$FAKE_BIN/dpkg-query"
# Arch installs the distribution's quickshell, but not over one that is there.
arch_install_command() {
  PATH="$1" FLOTSAM_INSTALLER_OS_RELEASE="$TMP_DIR/arch" FLOTSAM_INSTALLER_QT_VERSION="6.8.0" \
    "$ROOT/install.sh" --dry-run --no-service --force --yes | grep -F -- "+ sudo pacman -S"
}
grep -Eq " quickshell( |$)" <<< "$(arch_install_command "$(path_without quickshell)")"
refute " quickshell" "$(arch_install_command "$PATH")"

run_failure_case unknown "6.8.0" "unsupported distribution 'void'" --force
run_failure_case ubuntu "6.4.2" "Qt 6.4.2 is too old" --skip-deps --force
# apt-cache answers in the user's language unless LC_ALL=C; the cases unset a LC_ALL from outside.
# shellcheck disable=SC2016
fake apt-cache 'if [ "${LC_ALL:-}" = C ]; then
  printf "qt6-base-dev:\n  Installed: (none)\n  Candidate: 6.4.2+dfsg-21.1build5\n"
else
  printf "qt6-base-dev:\n  Installiert:           (keine)\n  Installationskandidat: 6.4.2+dfsg-21.1build5\n"
fi'
LC_ALL='' LANG=de_DE.UTF-8 run_failure_case ubuntu "6.8.0" "Ubuntu 24.04 and older: not supported" --force
fake apt-cache "printf 'qt6-base-dev:\n  Installed: (none)\n  Candidate: 6.8.2+dfsg-9\n'"
# apt installs only packages it has a candidate for, not names that only other packages mention.
# Like the real one, this apt-cache goes on writing after the Candidate line.
# shellcheck disable=SC2016
fake apt-cache 'case "$*" in
  "show "*) exit 0 ;;
  *libqt6svg6) [ "${LC_ALL:-}" = C ] && printf "libqt6svg6:\n  Installed: (none)\n  Candidate: 6.8.2-3\n" \
    && sleep 0.2 && printf "  Version table:\n" ;;
  *) printf "%s:\n  Installed: (none)\n  Candidate: (none)\n" "$2" ;;
esac'
# shellcheck disable=SC2016
LC_ALL='' LANG=de_DE.UTF-8 bash -c 'source "$1"; DISTRO_FAMILY=apt; is_package_available libqt6svg6 && ! is_package_available polkit-1' \
  _ "$ROOT/install.sh"
fake apt-cache "printf 'qt6-base-dev:\n  Installed: (none)\n  Candidate: 6.8.2+dfsg-9\n'"
# Debian 13's wayland-protocols is too old to build Quickshell: nothing is installed. It goes on
# with the one from the backports, or when there is nothing to build.
fake sudo "echo \"\$*\" >> '$TMP_DIR/calls'"
fake dpkg-query 'exit 1'
apt_install() {
  : > "$TMP_DIR/calls"
  fake apt-cache "printf 'x:\n  Installed: (none)\n  Candidate: $1\n'"
  # shellcheck disable=SC2016
  bash -c 'source "$1"; DISTRO_FAMILY=apt; QUICKSHELL_MODE="$2"; apt_install_dependencies' _ "$ROOT/install.sh" "$2" 2>&1
}
if output="$(apt_install 1.44-1 force)"; then
  printf 'A wayland-protocols 1.44 was accepted.\n' >&2
  exit 1
fi
grep -Fq -- "apt install -t trixie-backports wayland-protocols" <<< "$output"
refute "apt-get install" "$(< "$TMP_DIR/calls")"
apt_install "1.47-1~bpo13+1" force > /dev/null
grep -Fq -- "apt-get install" "$TMP_DIR/calls"
apt_install 1.44-1 skip > /dev/null
grep -Fq -- "apt-get install" "$TMP_DIR/calls"
rm "$FAKE_BIN/sudo" "$FAKE_BIN/dpkg-query" "$TMP_DIR/calls"
fake apt-cache "printf 'qt6-base-dev:\n  Installed: (none)\n  Candidate: 6.8.2+dfsg-9\n'"
# Like apt-cache, zypper goes on writing after the match.
fake rpm 'exit 1'
fake zypper 'printf "<solvable name=\"cava\"/>\n"; sleep 0.2; printf "</solvable-list>\n"'
# shellcheck disable=SC2016
bash -c 'source "$1"; DISTRO_FAMILY=zypper; is_package_available cava' _ "$ROOT/install.sh"
# The user, who looks for the packages, can't fetch the repositories' lists: root does that first.
# shellcheck disable=SC2016
fake sudo '"$@"'
fake zypper "echo \"\$*\" >> '$TMP_DIR/calls'"
# shellcheck disable=SC2016
bash -c 'source "$1"; DISTRO_FAMILY=zypper; zypper_install_dependencies' _ "$ROOT/install.sh" > /dev/null 2>&1
[[ "$(head -n 1 "$TMP_DIR/calls")" == *" refresh" ]]
rm "$FAKE_BIN/rpm" "$FAKE_BIN/sudo" "$TMP_DIR/calls"
fake zypper
touch "$FLOTSAM_INSTALLER_OSTREE_MARKER"
run_failure_case fedora "6.8.0" "/usr is read-only here" --force
rm "$FLOTSAM_INSTALLER_OSTREE_MARKER"
# A packaged Quickshell older than 0.3.0 (Fedora 45 has 0.2.1) is refused; an own build would be rebuilt instead.
fake quickshell 'echo "quickshell 0.2.1, revision dacfa9d, distributed by: Fedora"'
run_failure_case fedora "6.8.0" "Quickshell 0.2.1 ($FAKE_BIN/quickshell) is older than 0.3.0" --force
# So is one that this run installs (Arch's package).
rm "$FAKE_BIN/quickshell"
# shellcheck disable=SC2016 # The fakes expand their own arguments.
fake sudo '"$@"'
# shellcheck disable=SC2016
fake pacman 'case "$1" in
  -Q) exit 1 ;;
  -S) printf "#!/bin/sh\necho \"quickshell 0.2.1, revision dacfa9d\"\n" > "$(dirname "$0")/quickshell"
      chmod +x "$(dirname "$0")/quickshell" ;;
esac'
# shellcheck disable=SC2016
if output="$(PATH="$FAKE_BIN:$(path_without quickshell)" bash -c 'source "$1"; DISTRO_FAMILY=arch; install_dependencies' _ "$ROOT/install.sh" 2>&1)"; then
  printf 'A quickshell 0.2.1 that the installer installed was accepted.\n' >&2
  exit 1
fi
grep -Fq -- "Quickshell 0.2.1" <<< "$output"
# Without the option the next run would install the same package again.
grep -Fq -- "run this installer again with --force-build-quickshell" <<< "$output"
rm -r "$FAKE_BIN/sudo" "$FAKE_BIN/pacman" "$FAKE_BIN/quickshell" "$FLOTSAM_INSTALLER_STATE_DIR"
fake quickshell 'echo "Quickshell 0.3.2 (revision 4f508be5, distributed by Arch Linux)"'
# dnf4's mark has no --skip-unavailable: the install goes on after the packages are in.
# shellcheck disable=SC2016
fake sudo '"$@"'
fake rpm 'exit 1'
fake dnf 'case "$*" in *mark*) exit 2 ;; esac'
# shellcheck disable=SC2016
bash -c 'source "$1"; DISTRO_FAMILY=dnf; dnf_install_dependencies' _ "$ROOT/install.sh" > /dev/null
rm -r "$FLOTSAM_INSTALLER_STATE_DIR"
# Packages that were there before stay out of flotsam's records: it never removes one it didn't
# install. Those that came in as dependencies become the user's there, and are noted so that
# --uninstall can mark them back.
# shellcheck disable=SC2016
fake rpm 'case "$2" in qt6-qtdeclarative|polkit|NetworkManager) exit 0 ;; *) exit 1 ;; esac'
fake dnf "case \"\$*\" in *repoquery*) printf 'qt6-qtdeclarative Dependency\npolkit User\nNetworkManager Dependency\n' ;; esac"
# shellcheck disable=SC2016
bash -c 'source "$1"; DISTRO_FAMILY=dnf; dnf_install_dependencies' _ "$ROOT/install.sh" > /dev/null
refute qt6-qtdeclarative "$(< "$FLOTSAM_INSTALLER_STATE_DIR/installed-runtime-deps.txt")"
refute polkit "$(< "$FLOTSAM_INSTALLER_STATE_DIR/installed-runtime-deps.txt")"
refute NetworkManager "$(< "$FLOTSAM_INSTALLER_STATE_DIR/installed-runtime-deps.txt")"
[[ "$(< "$FLOTSAM_INSTALLER_STATE_DIR/user-marked-deps.txt")" == $'qt6-qtdeclarative\nNetworkManager' ]]
rm -r "$FAKE_BIN/sudo" "$FAKE_BIN/rpm" "$FLOTSAM_INSTALLER_STATE_DIR"
fake dnf

if "$ROOT/install.sh" --dry-run --skip-quickshell --force-build-quickshell >/dev/null 2>&1; then
  printf 'Conflicting Quickshell options unexpectedly succeeded.\n' >&2
  exit 1
fi

# Once Quickshell is installed its build folder goes, not its source.
source_dir="$XDG_CACHE_HOME/flotsam-installer/quickshell-v0.3.2"
fake sudo
fake cmake "mkdir -p '$source_dir/build-flotsam'"
# shellcheck disable=SC2016
bash -c 'source "$1"; QUICKSHELL_MODE=force; prepare_quickshell_source() { :; }; build_quickshell' _ "$ROOT/install.sh" > /dev/null 2>&1 || true
[[ -d "$source_dir" && ! -e "$source_dir/build-flotsam" ]]
rm -r "$FAKE_BIN/sudo" "$FAKE_BIN/cmake" "$XDG_CACHE_HOME"

# GNOME, which can't show the island, is told so before anything happens.
gnome_output="$(XDG_CURRENT_DESKTOP=ubuntu:GNOME FLOTSAM_INSTALLER_OS_RELEASE="$TMP_DIR/ubuntu" \
  "$ROOT/install.sh" --dry-run --yes --force --skip-quickshell 2>&1)"
grep -Fq -- "flotsam can't run on GNOME" <<< "${gnome_output%%==>*}"

# An update stops an island that the service did not start before it replaces the files. What it
# installs is for every user, also when the one who installs it has a strict umask.
# shellcheck disable=SC2016
fake sudo '[ "$1" != cmake ] || "$@"'
fake cmake "echo \"cmake \$1\" >> '$TMP_DIR/calls'; [ \"\$1\" != --install ] || mkdir -p '$TMP_DIR/installed'"
fake quickshell "echo \"quickshell \$*\" >> '$TMP_DIR/calls'"
fake systemctl 'exit 1'
# shellcheck disable=SC2016
bash -c 'umask 077; source "$1"; build_flotsam' _ "$ROOT/install.sh" > /dev/null
[[ "$(stat -c %a "$TMP_DIR/installed")" == 755 ]]
[[ "$(tail -n 2 "$TMP_DIR/calls")" == $'quickshell kill --any-display -p /usr/share/flotsam\ncmake --install' ]]
# Where nothing starts it again, it says how to.
# shellcheck disable=SC2016
start_hint() { bash -c 'source "$1"; build_flotsam; FLOTSAM_STARTED=$2; print_start_hint' _ "$ROOT/install.sh" "$1"; }
grep -Fq -- "flotsam was stopped. Start flotsam with: flotsam" <<< "$(start_hint 0)"
refute "flotsam was stopped" "$(start_hint 1)"
# Also where the service exists but is disabled, because the compositor starts the island.
fake systemctl 'case "$*" in *is-enabled*|*is-active*) exit 1 ;; esac'
# shellcheck disable=SC2016
stopped_output="$(bash -c 'source "$1"; PREVIOUS_INSTALL=1; build_flotsam; configure_service; print_start_hint' _ "$ROOT/install.sh")"
[[ "$stopped_output" == *"flotsam was stopped. Start flotsam with: flotsam"*"enable it with: systemctl --user enable --now flotsam.service" ]]
rm -r "$FAKE_BIN/sudo" "$FAKE_BIN/cmake" "$FAKE_BIN/systemctl" "$TMP_DIR/calls" "$TMP_DIR/installed"
fake quickshell 'echo "Quickshell 0.3.2 (revision 4f508be5, distributed by Arch Linux)"'

# An update leaves a disabled service disabled (it may never have been enabled) and says how to enable it.
mkdir -p "$FLOTSAM_INSTALLER_STATE_DIR"
: > "$FLOTSAM_INSTALLER_STATE_DIR/install-manifest.txt"
fake systemctl 'case "$*" in *is-enabled*) exit 1 ;; esac'
service_output="$(FLOTSAM_INSTALLER_OS_RELEASE="$TMP_DIR/fedora" FLOTSAM_INSTALLER_QT_VERSION="6.8.0" \
  "$ROOT/install.sh" --dry-run --yes --skip-deps --skip-quickshell)"
grep -Fq -- "enable it with: systemctl --user enable --now flotsam.service" <<< "${service_output#*installation completed}"
refute "+ systemctl --user enable" "$service_output"
refute "Start flotsam with" "$service_output"
# Without the service it says how flotsam starts.
fake systemctl 'case "$*" in *is-active*) exit 1 ;; esac'
service_output="$(FLOTSAM_INSTALLER_OS_RELEASE="$TMP_DIR/fedora" FLOTSAM_INSTALLER_QT_VERSION="6.8.0" \
  "$ROOT/install.sh" --dry-run --yes --skip-deps --skip-quickshell --no-service)"
grep -Fxq -- "Start flotsam with: flotsam" <<< "${service_output#*installation completed}"
# It starts an enabled one again also from a shell of su or sudo -u, which has no XDG_RUNTIME_DIR.
# shellcheck disable=SC2016
fake systemctl '[ -d "$XDG_RUNTIME_DIR" ] || exit 1; [ "$2" != show-environment ] || echo WAYLAND_DISPLAY=wayland-1'
mkdir "$TMP_DIR/run"
service_output="$(env -u XDG_RUNTIME_DIR FLOTSAM_INSTALLER_RUNTIME_DIR="$TMP_DIR/run" FLOTSAM_INSTALLER_OS_RELEASE="$TMP_DIR/fedora" \
  FLOTSAM_INSTALLER_QT_VERSION="6.8.0" "$ROOT/install.sh" --dry-run --yes --skip-deps --skip-quickshell 2>&1)"
grep -Fq -- "+ systemctl --user enable --now flotsam.service" <<< "$service_output"
rm "$FAKE_BIN/systemctl" "$FLOTSAM_INSTALLER_STATE_DIR/install-manifest.txt"

# An update from Tide Island switches its service over to flotsam's once the new files are
# installed, and only then removes its files and state.
old_state="$FLOTSAM_INSTALLER_OLD_STATE_DIR"
wants="$TMP_DIR/config/systemd/user/graphical-session.target.wants"
mkdir -p "$old_state" "$wants" "$TMP_DIR/config/sway"
# Without a newline at the end, as CMake writes it.
printf '/usr/bin/tide-island\n/usr/share/tide-island/shell.qml' > "$old_state/install-manifest.txt"
ln -s /usr/lib/systemd/user/tide-island.service "$wants/tide-island.service"
printf 'bindsym Mod4+c exec quickshell ipc -p /usr/share/tide-island call tide toggleControlCenter\n' > "$TMP_DIR/config/sway/config"
update() {
  XDG_CONFIG_HOME="$TMP_DIR/config" FLOTSAM_INSTALLER_OS_RELEASE="$TMP_DIR/fedora" FLOTSAM_INSTALLER_QT_VERSION="6.8.0" \
    "$ROOT/install.sh" --dry-run --yes --skip-deps --skip-quickshell "$@" 2>&1
}
# The commands appear in this order.
in_order() {
  local output="$1" last=0 line
  shift
  for command in "$@"; do
    line="$(grep -nxF -- "  + $command" <<< "$output" | head -n1 | cut -d: -f1)" || true
    if [[ -z "$line" || "$line" -le "$last" ]]; then
      printf 'Missing or out of order: %s\n' "$command" >&2
      exit 1
    fi
    last="$line"
  done
}
fake systemctl
# A build folder that was configured for another path is removed, one for this clone is kept.
moved="$TMP_DIR/moved"
mkdir -p "$moved/build-release-installer"
cp "$ROOT/install.sh" "$moved/"
touch "$moved/CMakeLists.txt"
printf 'CMAKE_HOME_DIRECTORY:INTERNAL=/old/place/flotsam\n' > "$moved/build-release-installer/CMakeCache.txt"
moved_output="$(XDG_CONFIG_HOME="$TMP_DIR/config" FLOTSAM_INSTALLER_OS_RELEASE="$TMP_DIR/fedora" FLOTSAM_INSTALLER_QT_VERSION="6.8.0" \
  "$moved/install.sh" --dry-run --yes --skip-deps --skip-quickshell 2>&1)"
grep -Fq -- "Removing the build folder $moved/build-release-installer: it was configured for /old/place/flotsam" <<< "$moved_output"
grep -Fxq -- "  + rm -rf -- $moved/build-release-installer" <<< "$moved_output"
printf 'CMAKE_HOME_DIRECTORY:INTERNAL=%s\n' "$moved" > "$moved/build-release-installer/CMakeCache.txt"
moved_output="$(XDG_CONFIG_HOME="$TMP_DIR/config" FLOTSAM_INSTALLER_OS_RELEASE="$TMP_DIR/fedora" FLOTSAM_INSTALLER_QT_VERSION="6.8.0" \
  "$moved/install.sh" --dry-run --yes --skip-deps --skip-quickshell 2>&1)"
refute "rm -rf -- $moved/build-release-installer" "$moved_output"

update_output="$(update)"
in_order "$update_output" "sudo cmake --install $ROOT/build-release-installer" \
  "systemctl --user enable flotsam.service" "systemctl --user disable --now tide-island.service" \
  "quickshell kill --any-display -p /usr/share/tide-island" "systemctl --user start flotsam.service" \
  "sudo rm -f -- /usr/bin/tide-island" "sudo rm -f -- /usr/share/tide-island/shell.qml" "sudo rm -rf -- $old_state"
grep -Fq -- "$TMP_DIR/config/sway/config:1:bindsym Mod4+c exec quickshell ipc -p /usr/share/tide-island" <<< "$update_output"
# A disabled, stopped Tide Island leaves flotsam's service disabled and stopped.
rm "$wants/tide-island.service"
fake systemctl 'case "$*" in *is-enabled*|*is-active*) exit 1 ;; esac'
update_output="$(update)"
grep -Fq -- "The flotsam user service stays disabled, as Tide Island's was" <<< "${update_output#*installation completed}"
refute "+ systemctl --user enable" "$update_output"
refute "+ systemctl --user start" "$update_output"
in_order "$update_output" "systemctl --user disable --now tide-island.service" "sudo rm -rf -- $old_state"
ln -s /usr/lib/systemd/user/tide-island.service "$wants/tide-island.service"
# An enabled service that no manager can stop stops the update before it changes anything.
fake systemctl 'case "$*" in *show-environment*) exit 1 ;; esac'
if update_output="$(update)"; then
  printf 'An update with an unreachable user manager succeeded.\n' >&2
  exit 1
fi
grep -Fq -- "run the installer from your desktop session" <<< "$update_output"
refute "  + " "$update_output"
# Also when the link is in ~/.config and XDG_CONFIG_HOME is another folder.
home_wants="$TMP_DIR/home/.config/systemd/user/default.target.wants"
mkdir -p "$home_wants"
mv "$wants/tide-island.service" "$home_wants/"
if update_output="$(HOME="$TMP_DIR/home" update)"; then
  printf 'An update with an unreachable user manager succeeded.\n' >&2
  exit 1
fi
grep -Fq -- "run the installer from your desktop session" <<< "$update_output"
mv "$home_wants/tide-island.service" "$wants/"
rm -r "${TMP_DIR:?}/home"
# --uninstall works on a machine that only has Tide Island.
fake systemctl
update_output="$(update --uninstall)"
in_order "$update_output" "systemctl --user disable --now tide-island.service" "sudo rm -f -- /usr/bin/tide-island" \
  "sudo rm -rf -- $old_state"
rm "$FAKE_BIN/systemctl"

# The switch for real, not --dry-run. The fakes record what they are asked in calls; sudo runs
# only what stays out of the system's folders.
cat > "$FAKE_BIN/sudo" <<EOF
#!/bin/sh
echo "sudo \$*" >> "$TMP_DIR/calls"
for arg; do case "\$arg" in /usr*|/sys*|/etc*) exit 0 ;; esac; done
exec "\$@"
EOF
chmod +x "$FAKE_BIN/sudo"
# systemctl_answers ["<command>=<exit status>"]...: a fake user manager, whose other commands
# succeed. disable removes the unit's links, as systemd does also when it fails.
systemctl_answers() {
  local answers=("$@")
  # shellcheck disable=SC2016 # The fake expands its own $command.
  cat > "$FAKE_BIN/systemctl" <<EOF
#!/bin/bash
echo "systemctl \$*" >> "$TMP_DIR/calls"
[[ "\$*" != *"disable --now tide-island.service" ]] || rm -f "$wants/tide-island.service"
command="\$*"
command="\${command//--user /}"
command="\${command//--quiet /}"
[[ "\$command" != show-environment ]] || echo "\${MANAGER_ENVIRONMENT:-}"
$(for answer in "${answers[@]}"; do printf '[[ "$command" != "%s" ]] || exit %s\n' "${answer%=*}" "${answer#*=}"; done)
exit 0
EOF
  chmod +x "$FAKE_BIN/systemctl"
}
# quickshell kill succeeds when an island is running.
fake quickshell "case \"\$1\" in kill) echo \"quickshell \$*\" >> '$TMP_DIR/calls'; exit \"\${KILL_STATUS:-255}\" ;; esac"
switch() {
  : > "$TMP_DIR/calls"
  # shellcheck disable=SC2016
  XDG_CONFIG_HOME="$TMP_DIR/config/" bash -c 'source "$1"; FROM_OLD=1
    stop_old_island; configure_service; remove_old_install; echo "installation completed"; print_start_hint; print_old_name_hints' _ "$ROOT/install.sh" 2>&1
}
calls() { cat "$TMP_DIR/calls"; }
old_install() {
  rm -rf "$old_state" "$FLOTSAM_INSTALLER_STATE_DIR"
  mkdir -p "$old_state" "$FLOTSAM_INSTALLER_STATE_DIR"
  printf '/usr/bin/tide-island\n/usr/share/fonts/shared.ttf' > "$old_state/install-manifest.txt"
  printf '/usr/bin/flotsam\n/usr/share/fonts/shared.ttf\n' > "$FLOTSAM_INSTALLER_STATE_DIR/install-manifest.txt"
}
# The unit of 1.0.23 and 1.0.24, which systemd does not know: enabled by its link only, and its
# disable fails after removing the link. flotsam's is enabled first.
old_install
systemctl_answers "is-enabled tide-island.service=4" "is-active tide-island.service=4" \
  "disable --now tide-island.service=5"
switch_output="$(switch)"
in_order "$(sed 's/^/  + /' "$TMP_DIR/calls")" "systemctl --user enable flotsam.service" \
  "systemctl --user disable --now tide-island.service"
[[ ! -e "$wants/tide-island.service" && ! -e "$old_state" ]]
# A file listed in both manifests stays.
grep -Fxq -- "sudo rm -f -- /usr/bin/tide-island" <<< "$(calls)"
refute "shared.ttf" "$(calls)"
# A failed enable leaves the old island as it was: still enabled and running.
old_install
ln -s /usr/lib/systemd/user/tide-island.service "$wants/tide-island.service"
systemctl_answers "enable flotsam.service=1"
if switch_output="$(switch)"; then
  printf 'A switch whose enable failed succeeded.\n' >&2
  exit 1
fi
refute "disable" "$(calls)"
refute "start" "$(calls)"
refute "kill" "$(calls)"
[[ -L "$wants/tide-island.service" && -e "$old_state/install-manifest.txt" ]]
# Run again after an interruption that had removed the old unit and its link: systemd no longer
# knows it, and disable fails.
old_install
rm "$wants/tide-island.service"
systemctl_answers "is-enabled tide-island.service=4" "is-active tide-island.service=4" \
  "disable --now tide-island.service=1"
switch_output="$(switch)"
[[ ! -e "$old_state" ]]
# The hints skip Tide Island's settings and their backup copies, not other folders whose names
# start the same, and never show the line with the stored password.
old_install
mkdir -p "$TMP_DIR/config/tide-island-backup" "$TMP_DIR/config/dotfiles" "$TMP_DIR/config/tide-island" \
  "$TMP_DIR/config/tide-island.bak" "$TMP_DIR/config/tide-island-scripts"
for dir in tide-island tide-island-backup tide-island.bak; do
  printf 'avatar ~/.config/tide-island/me.png\n' > "$TMP_DIR/config/$dir/userconfig.json"
done
printf 'quickshell ipc -p /usr/share/tide-island call tide lock\n' > "$TMP_DIR/config/tide-island-scripts/lock.sh"
printf '"tlpSudoPassword": "hunter2", "lock": "~/.config/tide-island/lock"\nlock = ~/.config/tide-island/lock\n' \
  > "$TMP_DIR/config/dotfiles/settings"
printf 'Description=tide-island\n' > "$TMP_DIR/config/systemd/user/notes.conf"
systemctl_answers
switch_output="$(switch)"
grep -Fxq -- "$TMP_DIR/config/dotfiles/settings:2:lock = ~/.config/tide-island/lock" <<< "$switch_output"
grep -Fq -- "$TMP_DIR/config/sway/config:1:" <<< "$switch_output"
refute "hunter2" "$switch_output"
refute "userconfig.json" "$switch_output"
grep -Fq -- "$TMP_DIR/config/tide-island-scripts/lock.sh:1:" <<< "$switch_output"
refute "notes.conf" "$switch_output"
# Also one that systemd no longer starts, because it crashed too often just before.
old_install
ln -s /usr/lib/systemd/user/tide-island.service "$wants/tide-island.service"
systemctl_answers
switch_output="$(switch)"
in_order "$(sed 's/^/  + /' "$TMP_DIR/calls")" "systemctl --user reset-failed flotsam.service" "systemctl --user start flotsam.service"
# A service that its condition skips (a desktop with its own panel) is said to be skipped.
old_install
systemctl_answers "is-active flotsam.service=3"
switch_output="$(XDG_CURRENT_DESKTOP=KDE MANAGER_ENVIRONMENT=WAYLAND_DISPLAY=wayland-1 switch)"
grep -Fq -- "flotsam.service did not start" <<< "${switch_output#*installation completed}"
grep -Fq -- "ExecCondition=" <<< "${switch_output#*installation completed}"
# One that a compositor started from a TTY never tells its display needs the compositor's autostart.
old_install
switch_output="$(XDG_CURRENT_DESKTOP=river WAYLAND_DISPLAY=wayland-1 switch)"
grep -Fq -- "your compositor doesn't pass WAYLAND_DISPLAY to systemd" <<< "${switch_output#*installation completed}"
refute "ExecCondition" "$switch_output"
# Plain sway never starts graphical-session.target, so nothing starts the service at the next login:
# the compositor's autostart must. Also when the service runs now.
old_install
systemctl_answers "is-active graphical-session.target=3"
switch_output="$(XDG_CURRENT_DESKTOP=sway WAYLAND_DISPLAY=wayland-1 MANAGER_ENVIRONMENT=WAYLAND_DISPLAY=wayland-1 switch)"
grep -Fq -- "exec flotsam" <<< "${switch_output#*installation completed}"
old_install
systemctl_answers
switch_output="$(XDG_CURRENT_DESKTOP=sway WAYLAND_DISPLAY=wayland-1 MANAGER_ENVIRONMENT=WAYLAND_DISPLAY=wayland-1 switch)"
refute "exec flotsam" "$switch_output"
systemctl_answers "is-active flotsam.service=3"
# Over SSH or from a TTY systemd has no display: the service is only enabled. Started, the launcher
# would fail until the start limit, which would still hold at the next login.
: > "$TMP_DIR/calls"
# shellcheck disable=SC2016
service_output="$(env -u WAYLAND_DISPLAY bash -c 'source "$1"; configure_service; print_start_hint' _ "$ROOT/install.sh" 2>&1)"
grep -Fxq -- "systemctl --user enable flotsam.service" "$TMP_DIR/calls"
grep -Fq -- "flotsam starts the next time you log in" <<< "$service_output"
: > "$TMP_DIR/calls"
# shellcheck disable=SC2016
MANAGER_ENVIRONMENT=WAYLAND_DISPLAY=wayland-1 bash -c 'source "$1"; configure_service' _ "$ROOT/install.sh" > /dev/null
grep -Fxq -- "systemctl --user enable --now flotsam.service" "$TMP_DIR/calls"
# On GNOME nobody is told to start it by hand.
old_install
switch_output="$(XDG_CURRENT_DESKTOP=ubuntu:GNOME MANAGER_ENVIRONMENT=WAYLAND_DISPLAY=wayland-0 switch)"
grep -Fq -- "flotsam.service did not start: flotsam can't run on GNOME" <<< "${switch_output#*installation completed}"
refute "ExecCondition" "$switch_output"
# Without a desktop session (SSH, a TTY) it has nothing to start in yet: without a display the
# launcher fails, also when systemd hasn't noticed yet.
old_install
systemctl_answers
switch_output="$(XDG_CURRENT_DESKTOP='' WAYLAND_DISPLAY='' switch)"
grep -Fq -- "flotsam starts the next time you log in" <<< "${switch_output#*installation completed}"
old_install
systemctl_answers "is-active flotsam.service=3"
switch_output="$(XDG_CURRENT_DESKTOP='' WAYLAND_DISPLAY='' switch)"
grep -Fq -- "flotsam starts the next time you log in" <<< "${switch_output#*installation completed}"
refute "flotsam.service" "$switch_output"
# An island started outside systemd is stopped, and nothing starts flotsam: say how to.
old_install
systemctl_answers "show-environment=1"
switch_output="$(KILL_STATUS=0 switch)"
grep -Fq -- "Tide Island was stopped. Start flotsam with: flotsam" <<< "$switch_output"
# Also where the services are disabled, which is said too.
old_install
systemctl_answers "is-enabled tide-island.service=1" "is-active tide-island.service=3" "is-enabled flotsam.service=1"
switch_output="$(KILL_STATUS=0 switch)"
grep -Fq -- "Tide Island was stopped. Start flotsam with: flotsam" <<< "$switch_output"
grep -Fq -- "The flotsam user service stays disabled, as Tide Island's was" <<< "$switch_output"
# Also when a later step fails.
old_install
systemctl_answers "show-environment=1"
mv "$FAKE_BIN/sudo" "$TMP_DIR/sudo"
fake sudo 'exit 1'
if switch_output="$(KILL_STATUS=0 switch)"; then
  printf 'A switch whose sudo failed succeeded.\n' >&2
  exit 1
fi
grep -Fq -- "Tide Island was stopped. Start flotsam with: flotsam" <<< "$switch_output"
mv "$TMP_DIR/sudo" "$FAKE_BIN/sudo"
# A running service that was stopped is started again when a step right after fails.
old_install
fake systemctl 'echo "systemctl $*" >> "'"$TMP_DIR"'/calls"
case "$*" in
  *"disable --now tide-island.service") touch "'"$TMP_DIR"'/disabled" ;;
  *daemon-reload) [ ! -e "'"$TMP_DIR"'/disabled" ] ;;
esac'
if switch_output="$(switch)"; then
  printf 'A switch whose daemon-reload failed succeeded.\n' >&2
  exit 1
fi
[[ "$(tail -n 1 "$TMP_DIR/calls")" == "systemctl --user start flotsam.service" ]]
rm "$TMP_DIR/disabled"
# Not during --uninstall.
: > "$TMP_DIR/calls"
# shellcheck disable=SC2016
if bash -c 'source "$1"; FROM_OLD=1; UNINSTALL=1; stop_old_island' _ "$ROOT/install.sh" > /dev/null 2>&1; then
  printf 'An uninstall whose daemon-reload failed succeeded.\n' >&2
  exit 1
fi
refute "start flotsam.service" "$(calls)"
rm "$TMP_DIR/disabled"
rm -rf "$TMP_DIR"/config/tide-island* "$TMP_DIR/config/dotfiles" "$TMP_DIR/config/systemd/user/notes.conf" "$FAKE_BIN/sudo" "$FAKE_BIN/systemctl" \
  "$FLOTSAM_INSTALLER_STATE_DIR" "$old_state"
fake quickshell 'echo "Quickshell 0.3.2 (revision 4f508be5, distributed by Arch Linux)"'

# Upstream's package next to flotsam: a warning, and the same hints.
fake rpm 'case "$*" in "-q tide-island") exit 0 ;; *) exit 1 ;; esac'
update_output="$(update)"
grep -Fq -- "the tide-island package is installed: its island would run next to flotsam's" <<< "$update_output"
grep -Fq -- "$TMP_DIR/config/sway/config:1:" <<< "$update_output"
rm "$FAKE_BIN/rpm"
mkdir -p "$old_state"

# Its records become flotsam's: its Quickshell build is still the installer's own (not a package
# too old to use), and its package lists join flotsam's.
printf 'version=v0.3.0\ncommit=59e9c47b0eb48a9e4bcf9631fa062ee939bd2e83\nqt=6.8.0\n' > "$old_state/quickshell-source-build.txt"
printf 'cmake\nninja-build\n' > "$old_state/installed-build-deps.txt"
mkdir -p "$FLOTSAM_INSTALLER_STATE_DIR"
printf 'ninja-build\ncli11-devel\n' > "$FLOTSAM_INSTALLER_STATE_DIR/installed-build-deps.txt"
fake quickshell 'echo "quickshell 0.2.1, revision dacfa9d, distributed by: Tide Island source installer"'
# shellcheck disable=SC2016
bash -c 'source "$1"; check_packaged_quickshell' _ "$ROOT/install.sh"
# shellcheck disable=SC2016
fake sudo '"$@"'
# shellcheck disable=SC2016
bash -c 'source "$1"; FROM_OLD=1; adopt_old_state' _ "$ROOT/install.sh"
[[ "$(< "$FLOTSAM_INSTALLER_STATE_DIR/installed-build-deps.txt")" == $'cli11-devel\ncmake\nninja-build' ]]
[[ "$(< "$FLOTSAM_INSTALLER_STATE_DIR/quickshell-source-build.txt")" == "$(< "$old_state/quickshell-source-build.txt")" ]]
rm -r "$FAKE_BIN/sudo" "$old_state" "$FLOTSAM_INSTALLER_STATE_DIR" "$TMP_DIR/config"
fake quickshell 'echo "Quickshell 0.3.2 (revision 4f508be5, distributed by Arch Linux)"'

# Verify --check-deps outputs dependency reporting
check_output="$("$ROOT/install.sh" --check-deps)"
grep -Fq -- "flotsam Dependency Status" <<< "$check_output"
grep -Fq -- "Core Runtime Dependencies" <<< "$check_output"
grep -Fq -- "Feature-Specific Dependencies" <<< "$check_output"

# Without cliphist only the clipboard history is missing.
check_output="$(PATH="$(path_without cliphist)" "$ROOT/install.sh" --check-deps)"
grep -Fq -- "cliphist               - Clipboard history (Optional, package: cliphist)" <<< "$check_output"

# The package to install for pkexec is one the distribution has.
for case in ubuntu:pkexec opensuse:pkexec fedora:polkit arch:polkit; do
  check_output="$(FLOTSAM_INSTALLER_OS_RELEASE="$TMP_DIR/${case%%:*}" PATH="$(path_without pkexec)" "$ROOT/install.sh" --check-deps)"
  grep -Fq -- "(battery limit, TLP modes) (Optional, package: ${case#*:})" <<< "$check_output"
done

for case in ubuntu:rfkill fedora:util-linux; do
  check_output="$(FLOTSAM_INSTALLER_OS_RELEASE="$TMP_DIR/${case%%:*}" PATH="$(path_without rfkill)" "$ROOT/install.sh" --check-deps)"
  grep -Fq -- "soft-blocked (Optional, package: ${case#*:})" <<< "$check_output"
done
for case in ubuntu:network-manager fedora:NetworkManager arch:networkmanager; do
  check_output="$(FLOTSAM_INSTALLER_OS_RELEASE="$TMP_DIR/${case%%:*}" PATH="$(path_without nmcli)" "$ROOT/install.sh" --check-deps)"
  grep -Fq -- "connection manager (Optional, package: ${case#*:})" <<< "$check_output"
done

# It suggests only what the package manager has.
fake rpm 'exit 1'
fake dnf 'case "$*" in *wf-recorder*) exit 1 ;; esac'
check_output="$(FLOTSAM_INSTALLER_OS_RELEASE="$TMP_DIR/fedora" PATH="$(path_without cliphist wf-recorder)" "$ROOT/install.sh" --check-deps)"
command="$(grep -F "sudo dnf install" <<< "$check_output")"
[[ "$command" == *cliphist* ]]
refute wf-recorder "$command"
grep -Fxq -- "Your package manager didn't find: wf-recorder. Your distribution may not package them, or its package lists are old." <<< "$check_output"
rm "$FAKE_BIN/rpm"
fake dnf

# One of the lockers that Lock looks for is enough. Without any it names one that the distribution has.
lockers="$(sed -n 's/.*command -v \([a-z]*lock\) .*/\1/p' "$ROOT/qml/controlcenter/ControlCenterLayer.qml")"
[[ "$(wc -w <<< "$lockers")" -ge 3 ]]
for locker in $lockers; do
  fake "$locker"
  # shellcheck disable=SC2086
  check_output="$(PATH="$FAKE_BIN:$(path_without $lockers)" "$ROOT/install.sh" --check-deps)"
  rm "$FAKE_BIN/$locker"
  grep -Fq -- "[✓] $locker" <<< "$check_output"
done
for case in fedora:swaylock arch:gtklock; do
  check_output="$(FLOTSAM_INSTALLER_OS_RELEASE="$TMP_DIR/${case%%:*}" PATH="$(path_without gtklock swaylock hyprlock)" "$ROOT/install.sh" --check-deps)"
  grep -Fq -- "(Optional, package: ${case#*:})" <<< "$check_output"
done

# The timer needs pw-play and its sound. A package that has two missing tools is suggested once.
for case in ubuntu:pipewire-bin fedora:pipewire-utils opensuse:pipewire-tools arch:pipewire-audio; do
  check_output="$(FLOTSAM_INSTALLER_SOUNDS="$TMP_DIR/no-sounds" FLOTSAM_INSTALLER_OS_RELEASE="$TMP_DIR/${case%%:*}" \
    PATH="$(path_without pw-play pw-mon)" "$ROOT/install.sh" --check-deps)"
  grep -Fq -- "Sound of the timer (Optional, package: ${case#*:})" <<< "$check_output"
  grep -Fq -- "Sound of the timer (Optional, package: sound-theme-freedesktop)" <<< "$check_output"
  [[ "$(grep -F -- "${case#*:}" <<< "$check_output" | tail -1 | grep -Fo -- "${case#*:}" | wc -l)" == 1 ]]
done

# Another notification daemon is named, in a session. $$ is this test, bash.
fake dbus-send "echo '   uint32 $$'"
check_output="$(DBUS_SESSION_BUS_ADDRESS=unix:path=/nowhere PATH="$FAKE_BIN:$PATH" "$ROOT/install.sh" --check-deps)"
grep -Fq -- "Notifications go to $(< /proc/$$/comm), not to flotsam" <<< "$check_output"
check_output="$(DBUS_SESSION_BUS_ADDRESS='' PATH="$FAKE_BIN:$PATH" "$ROOT/install.sh" --check-deps)"
refute "Notifications go to" "$check_output"
# flotsam's own process is quickshell.
mkdir "$TMP_DIR/flotsam"
ln -s "$(command -v bash)" "$TMP_DIR/flotsam/quickshell"
"$TMP_DIR/flotsam/quickshell" -c 'sleep 20; :' > /dev/null 2>&1 &
flotsam_pid=$!
fake dbus-send "echo '   uint32 $flotsam_pid'"
check_output="$(DBUS_SESSION_BUS_ADDRESS=unix:path=/nowhere PATH="$FAKE_BIN:$PATH" "$ROOT/install.sh" --check-deps)"
kill "$flotsam_pid"
refute "Notifications go to" "$check_output"
rm "$FAKE_BIN/dbus-send"

# It counts as installed where a user's PATH doesn't have it, as on Debian.
mkdir "$FLOTSAM_INSTALLER_SBIN"
ln -s /bin/true "$FLOTSAM_INSTALLER_SBIN/rfkill"
check_output="$(PATH="$(path_without rfkill)" "$ROOT/install.sh" --check-deps)"
grep -Fq -- "[✓] rfkill" <<< "$check_output"

# A power profiles service the system bus can start (tuned-ppd, found without its command)
# counts; power-profiles-daemon would conflict with it.
fake dbus-send 'case "$*" in *ListActivatableNames*) echo "      string \"net.hadess.PowerProfiles\"";; esac'
check_output="$(PATH="$FAKE_BIN:$(path_without tuned-ppd)" "$ROOT/install.sh" --check-deps)"
refute "power-profiles-daemon" "$check_output"
# Without a service or TLP it names both.
fake dbus-send
check_output="$(PATH="$FAKE_BIN:$(path_without tlp)" "$ROOT/install.sh" --check-deps)"
grep -Fq -- "(Optional, package: power-profiles-daemon or tuned-ppd)" <<< "$check_output"
rm "$FAKE_BIN/dbus-send"

# Verify dry-run uninstall executes cleanly
uninstall_output="$("$ROOT/install.sh" --dry-run --uninstall)"
grep -Fxq -- "  + quickshell kill --any-display -p /usr/share/flotsam" <<< "$uninstall_output"
grep -Fq -- "flotsam uninstallation complete" <<< "$uninstall_output"
grep -Fq -- "preserved" <<< "$uninstall_output"

# Clean-up and uninstall keep build packages that are runtime packages too: in both lists, or
# recorded as build-only by an older installer.
mkdir -p "$FLOTSAM_INSTALLER_STATE_DIR"
# shellcheck disable=SC2016
fake sudo '"$@"'
for manager in pacman apt-get dnf zypper; do
  fake "$manager" "[ \"\$1\" = -s ] || echo $manager \"\$*\" >> '$TMP_DIR/removed'"
done
fake rpm
# No package came in as a dependency, whatever this machine's apt-mark says.
fake apt-mark
# Installed is every package that $TMP_DIR/removed doesn't name.
fake dpkg-query "grep -Eqs -- \"(^| )\$3( |\$)\" '$TMP_DIR/removed' || echo 'install ok installed'"
# clean_up <family> <package>...: the clean-up right after an install that installed these;
# $earlier names one that an earlier run had recorded, clean=0 leaves out --clean-build-deps.
clean_up() {
  printf '%s\n' "${earlier:-}" > "$FLOTSAM_INSTALLER_STATE_DIR/installed-build-deps.txt"
  : > "$TMP_DIR/removed"
  # shellcheck disable=SC2016
  bash -c 'source "$1"; DISTRO_FAMILY="$2"; CLEAN_BUILD_DEPS="$3"; ASSUME_YES=1; record_installed_packages build "${@:4}"
    clean_build_dependencies' _ "$ROOT/install.sh" "$1" "${clean:-1}" "${@:2}" > /dev/null
  cat "$TMP_DIR/removed"
}
grep -Fxq -- "apt-get remove -y qt6-base-dev" <<< "$(clean_up apt qt6-base-dev qt6-wayland libqt6svg6)"
grep -Fxq -- "pacman -Ru --noconfirm cli11" <<< "$(clean_up arch cli11 jemalloc)"
grep -Fxq -- "dnf remove -y --setopt=clean_requirements_on_remove=0 cmake" <<< "$(clean_up dnf cmake jemalloc)"
# --yes alone keeps them, as Enter at the question does.
[[ -z "$(clean=0 clean_up apt cmake)" ]]
[[ "$(< "$FLOTSAM_INSTALLER_STATE_DIR/installed-build-deps.txt")" == cmake ]]
# apt-get, dnf and zypper remove also what needs them, and what needs that. That may go if it came
# in as a dependency, like what came in with them; not if the user installed it.
# shellcheck disable=SC2016
fake rpm 'case "$*" in
  "-e --test --allmatches cmake") needed_by=cmake-data ;;
  "-e --test --allmatches cmake-data") needed_by=kdevelop ;;
  "-q --qf %{NAME}\n "*) echo "$4" | sed "s/-[0-9].*//"; exit ;;
  "-q --whatrecommends kdevelop "*) [ -n "${RECOMMENDED:-}" ] && echo qtcreator || echo "no package recommends $3"; exit ;;
  *) exit ;;
esac
printf "error: Failed dependencies:\n\t%s is needed by (installed) %s-1-1.fc43.x86_64\n" "$4" "$needed_by" >&2
exit 1'
fake dnf "case \"\$*\" in *repoquery*) cat '$TMP_DIR/reasons' ;; *) echo dnf \"\$*\" >> '$TMP_DIR/removed' ;; esac"
printf 'cmake-data Dependency\nkdevelop Dependency\n' > "$TMP_DIR/reasons"
grep -Fxq -- "dnf remove -y --setopt=clean_requirements_on_remove=0 cmake" <<< "$(earlier=cmake clean_up dnf jemalloc)"
printf 'cmake-data Dependency\nkdevelop User\n' > "$TMP_DIR/reasons"
[[ -z "$(clean_up dnf cmake)" ]]
[[ "$(< "$FLOTSAM_INSTALLER_STATE_DIR/installed-build-deps.txt")" == cmake ]]
# Also if it is flotsam's runtime package, which flotsam still needs.
printf 'kdevelop\n' > "$FLOTSAM_INSTALLER_STATE_DIR/installed-runtime-deps.txt"
[[ -z "$(clean_up dnf cmake)" ]]
rm "$FLOTSAM_INSTALLER_STATE_DIR/installed-runtime-deps.txt"
# Nor if a program the user installed recommends one of them: it may be in use, and apt and dnf
# autoremove keep it too.
printf 'cmake-data Dependency\nkdevelop Dependency\n' > "$TMP_DIR/reasons"
[[ -z "$(RECOMMENDED=1 clean_up dnf cmake)" ]]
# Without the package manager's answer everything counts as installed by the user.
[[ -z "$(clean_up zypper cmake)" ]]
fake apt-get "case \"\$*\" in \"-s remove\"*) echo 'Remv cmake-data [3.31]' ;; *) echo apt-get \"\$*\" >> '$TMP_DIR/removed' ;; esac"
[[ -z "$(clean_up apt cmake)" ]]
# apt-mark names the other architectures' packages with theirs.
fake apt-mark 'echo cmake-data:i386'
[[ -z "$(clean_up apt cmake)" ]]
fake apt-mark 'echo cmake-data'
grep -Fxq -- "apt-get remove -y cmake" <<< "$(clean_up apt cmake)"
# Not one an earlier run recorded that the user installed something for since (git-lfs needs git): it
# stays in the record too.
fake apt-get "case \"\$*\" in \"-s remove git\") printf 'Remv git-lfs [3.6]\nRemv git [2.47]\n' ;; \"-s remove\"*) ;; *) echo apt-get \"\$*\" >> '$TMP_DIR/removed' ;; esac"
[[ "$(earlier=git clean_up apt cmake)" == "apt-get remove -y cmake" ]]
[[ "$(< "$FLOTSAM_INSTALLER_STATE_DIR/installed-build-deps.txt")" == git ]]
# Also when git-lfs came in as a dependency: what only recommends it is not in apt-get's list.
fake apt-mark 'echo git-lfs'
fake apt-cache "case \"\$*\" in *rdepends*git-lfs) printf 'git-lfs\nReverse Depends:\n  gitg\n' ;; esac"
[[ "$(earlier=git clean_up apt cmake)" == "apt-get remove -y cmake" ]]
fake apt-mark
# It stops at the first package the user installed.
fake apt-get "case \"\$*\" in \"-s remove cmake\") printf 'Remv kdevelop [5.6]\nRemv cmake-data [3.31]\nRemv cmake [3.31]\n' ;; esac"
fake apt-cache "echo \"\$*\" >> '$TMP_DIR/apt-cache'"
[[ -z "$(clean_up apt cmake)" ]]
refute cmake-data "$(< "$TMP_DIR/apt-cache")"
rm "$FAKE_BIN/apt-cache"
# Nor when the answer is not what needs them. Without --allmatches rpm checks nothing for a name
# installed for two architectures, and dnf remove takes both.
# shellcheck disable=SC2016
fake rpm 'case "$*" in
  "-e --test --allmatches wine") printf "error: Failed dependencies:\n\twine-core(x86-32) is needed by (installed) lutris-0.5.19-1.fc43.noarch\n" >&2 ;;
  "-e --test --allmatches steam") exit 0 ;;
  "-e --test wine"|"-e --test steam") printf "error: \"%s\" specifies multiple packages:\n  %s-1-1.fc43.x86_64\n  %s-1-1.fc43.i686\n" "$3" "$3" "$3" >&2 ;;
  "-e --test"*) echo "error: cannot open Packages database in /usr/lib/sysimage/rpm" >&2 ;;
  "-q --qf %{NAME}\n "*) echo "$4" | sed "s/-[0-9].*//"; exit 0 ;;
  *) exit 0 ;;
esac
exit 1'
: > "$TMP_DIR/reasons"
[[ -z "$(clean_up dnf wine)" ]]
grep -Fxq -- "dnf remove -y --setopt=clean_requirements_on_remove=0 steam" <<< "$(clean_up dnf steam)"
[[ -z "$(clean_up dnf cmake)" ]]
fake apt-get "[ \"\$1\" != -s ] || exit 100; echo apt-get \"\$*\" >> '$TMP_DIR/removed'"
[[ -z "$(clean_up apt cmake)" ]]
# What could not be removed stays in the record, but not the runtime package that stays on purpose.
fake apt-get "[ \"\$1\" = -s ] || exit 100"
[[ -z "$(clean_up apt cmake qt6-wayland)" ]]
[[ "$(< "$FLOTSAM_INSTALLER_STATE_DIR/installed-build-deps.txt")" == cmake ]]
fake rpm
fake apt-get "[ \"\$1\" = -s ] || echo apt-get \"\$*\" >> '$TMP_DIR/removed'"
printf 'cli11\njemalloc\n' > "$FLOTSAM_INSTALLER_STATE_DIR/installed-build-deps.txt"
uninstall_output="$(FLOTSAM_INSTALLER_OS_RELEASE="$TMP_DIR/arch" "$ROOT/install.sh" --dry-run --uninstall --remove-deps)"
grep -Fxq -- "  + sudo pacman -Ru --noconfirm cli11" <<< "$uninstall_output"
uninstall_output="$(FLOTSAM_INSTALLER_OS_RELEASE="$TMP_DIR/arch" "$ROOT/install.sh" --dry-run --uninstall --yes)"
refute "pacman -Ru" "$uninstall_output"
grep -Fq -- "Left installed (installed to build flotsam): cli11" <<< "$uninstall_output"
rm "$FAKE_BIN/sudo" "$FAKE_BIN/pacman" "$FAKE_BIN/apt-get" "$FAKE_BIN/rpm" "$FLOTSAM_INSTALLER_STATE_DIR/installed-build-deps.txt"
fake dnf
fake zypper

# --remove-deps leaves the libraries, and the packages other programs need: apt-get and dnf would
# remove those programs with them. Here cava is needed by another program, and psmisc by cava.
printf 'qt6-qtdeclarative\ncava\npsmisc\nbrightnessctl\n' > "$FLOTSAM_INSTALLER_STATE_DIR/installed-runtime-deps.txt"
# Nor do flotsam's packages keep each other: on openSUSE the Qt QML library needs the build tools.
printf 'cmake\n' > "$FLOTSAM_INSTALLER_STATE_DIR/installed-build-deps.txt"
# Like the real one, rpm answers in the user's language unless LC_ALL=C.
# shellcheck disable=SC2016
fake rpm 'needs() {
  if [ "${LC_ALL:-}" = C ]; then
    printf "error: Failed dependencies:\n\t%s is needed by (installed) %s\n" "$1" "$2" >&2
  else
    printf "Fehler: Fehlgeschlagene Abhängigkeiten:\n\t%s wird benötigt von (installiert) %s\n" "$1" "$2" >&2
  fi
  exit 1
}
case "$*" in
  "-e --test --allmatches cava") needs cava visualizer-1.0-1.fc43.x86_64 ;;
  "-e --test --allmatches psmisc") needs psmisc cava-0.10.4-1.fc43.x86_64 ;;
  "-e --test --allmatches cmake") needs cmake qt6-qtdeclarative-6.10.1-1.fc43.x86_64 ;;
  "-e --test --allmatches qt6-qtdeclarative") [ -z "${KDECONNECT:-}" ] || needs qt6-qtdeclarative kdeconnectd-25.08-1.fc43.x86_64 ;;
  "-q --qf %{NAME}\\n "*) echo "$4" | sed "s/-[0-9].*//" ;;
esac'
uninstall_output="$(LC_ALL='' LANG=de_DE.UTF-8 FLOTSAM_INSTALLER_OS_RELEASE="$TMP_DIR/fedora" "$ROOT/install.sh" --dry-run --uninstall --remove-deps)"
grep -Fxq -- "  + sudo dnf remove -y --setopt=clean_requirements_on_remove=0 brightnessctl" <<< "$uninstall_output"
grep -Fxq -- "  + sudo dnf remove -y --setopt=clean_requirements_on_remove=0 cmake" <<< "$uninstall_output"
# It says how to remove the rest: the libraries, and what came with the packages.
[[ "$(tail -n 2 <<< "$uninstall_output")" == $'  sudo dnf remove qt6-qtdeclarative\n  sudo dnf autoremove' ]]
# Not a library that a program the user installed needs: it may have been there before flotsam.
uninstall_output="$(KDECONNECT=1 FLOTSAM_INSTALLER_OS_RELEASE="$TMP_DIR/fedora" "$ROOT/install.sh" --dry-run --uninstall --remove-deps)"
refute "dnf remove qt6" "$uninstall_output"
# Every uninstall gives back to dnf what came in as dependencies before the install, for autoremove.
printf 'qt6-qtwayland\n' > "$FLOTSAM_INSTALLER_STATE_DIR/user-marked-deps.txt"
uninstall_output="$(FLOTSAM_INSTALLER_OS_RELEASE="$TMP_DIR/fedora" "$ROOT/install.sh" --dry-run --uninstall --yes)"
grep -Fxq -- "  + sudo dnf -q -y mark dependency qt6-qtwayland" <<< "$uninstall_output"
rm "$FLOTSAM_INSTALLER_STATE_DIR/user-marked-deps.txt" "$FLOTSAM_INSTALLER_STATE_DIR/installed-build-deps.txt"
printf 'libqt6svg6\ncava\npsmisc\nbrightnessctl\n' > "$FLOTSAM_INSTALLER_STATE_DIR/installed-runtime-deps.txt"
fake apt-get 'case "$*" in
  "-s remove cava") printf "Remv visualizer [1.0]\nRemv cava [0.10.4]\n" ;;
  "-s remove psmisc") printf "Remv visualizer [1.0]\nRemv cava [0.10.4]\nRemv psmisc [23.7]\n" ;;
esac'
uninstall_output="$(FLOTSAM_INSTALLER_OS_RELEASE="$TMP_DIR/ubuntu" "$ROOT/install.sh" --dry-run --uninstall --remove-deps --force)"
grep -Fxq -- "  + sudo env DEBIAN_FRONTEND=noninteractive apt-get remove -y brightnessctl" <<< "$uninstall_output"
# For real, not --dry-run: what stays is written back to the record. It goes on with only the records
# left.
cat > "$FAKE_BIN/sudo" <<'EOF'
#!/bin/sh
[ "$1" = -v ] && exit 0
for arg; do case "$arg" in /usr*|/sys*|/etc*) exit 0 ;; esac; done
exec "$@"
EOF
chmod +x "$FAKE_BIN/sudo"
fake systemctl
fake apt-mark
fake apt-get 'case "$*" in
  "-s remove cava") printf "Remv visualizer [1.0]\nRemv cava [0.10.4]\n" ;;
  "-s remove psmisc") printf "Remv psmisc-plugins [1.0]\nRemv psmisc [23.7]\n" ;;
  "-s remove"*) ;;
  *) [ ! -e "'"$TMP_DIR"'/locked" ] || exit 100; echo "apt-get $*" > "'"$TMP_DIR"'/removed" ;;
esac'
rm -f "$FLOTSAM_INSTALLER_STATE_DIR/install-manifest.txt"
real_uninstall() {
  # shellcheck disable=SC2016
  bash -c 'source "$1"; require_regular_user() { :; }; DISTRO_FAMILY=apt; REMOVE_DEPS=$2; uninstall_flotsam' \
    _ "$ROOT/install.sh" "$1" < /dev/null > /dev/null
}
: > "$TMP_DIR/removed"
touch "$TMP_DIR/locked"
real_uninstall 1 2> /dev/null
[[ "$(< "$FLOTSAM_INSTALLER_STATE_DIR/installed-runtime-deps.txt")" == $'cava\npsmisc\nbrightnessctl' ]]
rm "$TMP_DIR/locked"
real_uninstall 1
[[ "$(< "$TMP_DIR/removed")" == "apt-get remove -y brightnessctl" ]]
[[ "$(< "$FLOTSAM_INSTALLER_STATE_DIR/installed-runtime-deps.txt")" == $'cava\npsmisc' ]]
# Without --remove-deps and nobody to ask, everything stays installed and in the records, except
# what the user removed by hand.
printf 'cmake\nninja-build\n' > "$FLOTSAM_INSTALLER_STATE_DIR/installed-build-deps.txt"
printf 'brightnessctl\nlibqt6svg6\n' >> "$FLOTSAM_INSTALLER_STATE_DIR/installed-runtime-deps.txt"
echo 'ninja-build brightnessctl' > "$TMP_DIR/removed"
real_uninstall 0
[[ "$(< "$FLOTSAM_INSTALLER_STATE_DIR/installed-build-deps.txt")" == cmake ]]
[[ "$(< "$FLOTSAM_INSTALLER_STATE_DIR/installed-runtime-deps.txt")" == $'cava\npsmisc\nlibqt6svg6' ]]
# With only a kept Quickshell build left, it can still be removed.
rm "$FLOTSAM_INSTALLER_STATE_DIR"/installed-*-deps.txt
sed -i '2iecho "$*" >> "'"$TMP_DIR"'/calls"' "$FAKE_BIN/sudo"
built_quickshell() {
  : > "$TMP_DIR/calls"
  echo /usr/bin/quickshell | tee "$FLOTSAM_INSTALLER_STATE_DIR/quickshell-source-build.txt" \
    > "$FLOTSAM_INSTALLER_STATE_DIR/quickshell-install-manifest.txt"
}
built_quickshell
fake dpkg-query 'exit 1'
real_uninstall 1
[[ ! -e "$FLOTSAM_INSTALLER_STATE_DIR/quickshell-install-manifest.txt" ]]
grep -Fxq -- "rm -f -- /usr/bin/quickshell" "$TMP_DIR/calls"
grep -Fxq -- "rm -f -- /usr/bin/qs" "$TMP_DIR/calls"
# Not one that a package has replaced since: its files are the package's, and the records go.
mkdir -p "$FLOTSAM_INSTALLER_STATE_DIR"
built_quickshell
# shellcheck disable=SC2016
fake dpkg-query '[ "$*" = "-S /usr/bin/quickshell" ]'
real_uninstall 1
refute "/usr/bin/q" "$(< "$TMP_DIR/calls")"
[[ ! -e "$FLOTSAM_INSTALLER_STATE_DIR/quickshell-install-manifest.txt" ]]
# A dry run, which keeps the records, doesn't announce otherwise.
mkdir -p "$FLOTSAM_INSTALLER_STATE_DIR"
built_quickshell
uninstall_output="$(FLOTSAM_INSTALLER_OS_RELEASE="$TMP_DIR/ubuntu" "$ROOT/install.sh" --dry-run --uninstall --remove-deps)"
grep -Fq -- "leaving it alone" <<< "$uninstall_output"
refute "/usr/bin/q" "$uninstall_output"
# shellcheck disable=SC2016
bash -c 'source "$1"; DISTRO_FAMILY=apt; [[ ! -x /usr/bin/quickshell ]] || ! quickshell_needs_build' _ "$ROOT/install.sh"
# Nor is Quickshell built over the package's when asked to.
run_failure_case ubuntu "6.8.0" "/usr/bin/quickshell belongs to a package" --skip-deps --force-build-quickshell
rm "$FAKE_BIN/rpm" "$FAKE_BIN/apt-get" "$FAKE_BIN/apt-mark" "$FAKE_BIN/dpkg-query" "$FAKE_BIN/sudo" "$FAKE_BIN/systemctl"

# Uninstall keeps the records of a Quickshell build it keeps, so a later install knows it is its own.
for manager in rpm pacman dpkg-query; do fake "$manager" 'exit 1'; done
touch "$FLOTSAM_INSTALLER_STATE_DIR/quickshell-install-manifest.txt" "$FLOTSAM_INSTALLER_STATE_DIR/quickshell-source-build.txt"
uninstall_output="$("$ROOT/install.sh" --dry-run --uninstall --yes)"
refute "quickshell-source-build.txt" "$uninstall_output"
uninstall_output="$("$ROOT/install.sh" --dry-run --uninstall --remove-deps)"
grep -Fq -- "quickshell-source-build.txt" <<< "$uninstall_output"
rm -r "$FLOTSAM_INSTALLER_STATE_DIR"

printf 'Installer tests passed.\n'
