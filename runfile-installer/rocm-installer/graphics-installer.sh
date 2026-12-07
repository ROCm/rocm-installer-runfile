#!/bin/bash

# #############################################################################
# Copyright (C) 2024-2026 Advanced Micro Devices, Inc. All rights reserved.
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in
# all copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.  IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
# THE SOFTWARE.
# #############################################################################

# Graphics Installer Script
# Installs (or uninstalls) the bundled graphics packages (amdgpu-lib and the AMD packages it
# depends on).
#
# The bundle (component-graphics/<tag>) is the AMD graphics repository as pulled at build
# time (original metadata and packages). A release bundle is signed: the repository key is part
# of the bundle and is always used to verify it. A bundle pulled from an unsigned (internal)
# repository carries an UNSIGNED marker file and is installed without signature verification
# (a visible warning is printed); a missing key in a bundle without the marker is an error.
# It is used in place as a local repository:
# a temporary repository definition is created, the package manager installs amdgpu-lib
# (which resolves any third-party OS dependencies from the OS repositories), and the
# repository definition is removed again.

PROG="${PROG:-graphics-installer.sh}"

# Installer directory (where this script is located)
INSTALLER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Logs
GRAPHICS_INSTALLER_LOG_DIR="$PWD/logs"
GRAPHICS_INSTALLER_CURRENT_LOG="$GRAPHICS_INSTALLER_LOG_DIR/install_graphics_$(date +%s).log"

# Local temporary directory (removed by this script and by cleanup-install.sh)
GRAPHICS_TMP_DIR="$PWD/tmp"

# Graphics bundle location
EXTRACT_GRAPHICS_DIR="$INSTALLER_DIR/component-graphics"
GRAPHICS_PACKAGE="amdgpu-lib"
GRAPHICS_REPO_ID="amdgpu-graphics-local"
GRAPHICS_KEY_FILE_DEB="/etc/apt/keyrings/${GRAPHICS_REPO_ID}.gpg"

# Initialize script-specific variables
GRAPHICS_ACTION="Installing"   # word used in the "<action> graphics for <distro>" message
PROMPT_USER=0
VERBOSE=0
PACKAGE_TYPE=""
GRAPHICS_TAG=""
GRAPHICS_DIR=""

SUDO=""
[[ $(id -u) -ne 0 ]] && SUDO="sudo"


###### Functions ###############################################################

usage() {
cat <<END_USAGE
Usage: bash $PROG [options]

[options]:
    help    = Displays this help information.

    Install:
    --------
        install = Install the bundled graphics packages (amdgpu-lib).
        check   = Check that graphics can be installed here (bundle present for this distro).

    Uninstall:
    ----------
        uninstall = Uninstall the graphics packages (amdgpu-lib and the AMD packages that were
                    installed with it) using the package manager (apt-get remove / dnf remove).
                    * Fails if graphics is not installed.
                    * Fails, changing nothing, if other installed packages depend on the AMD
                      graphics packages (they are listed: remove them first).
                    * Only the AMD graphics packages are removed: all third-party packages
                      (installed with deps=install / deps=install-only, or by the package manager
                      as dependencies) are left installed.

    Dependencies (third-party packages of the graphics packages):
    -------------------------------------------------------------
        deps=<arg>

        <arg>
            list         = List the third-party packages required by the graphics packages.
            validate     = Show which of them are not installed.
            install-only = Install the missing ones (no graphics packages).
        out=<file>   = Write the package names (one per line) to <file> (list: required,
                       validate: missing) and the number checked to <file>.total.

    Information/Debug:
    ------------------
        prompt    = Run the installer with user prompts.
        verbose   = Run installer with verbose logging.

Notes:
    - The graphics packages are installed from the bundle included in this installer.
    - Third-party dependencies of the graphics packages are installed by the package manager
      from the OS repositories, so network access is required unless they are already installed.
      On RPM distros they are installed first, before the graphics packages (best effort), so
      the OS packages do not end up depending on the AMD packages for their libraries.
    - Uninstall does not need the bundle or network access.

+++++++++++++++++++++++++++++++
Usage examples:
+++++++++++++++++++++++++++++++

    bash $PROG install
    bash $PROG install verbose
    bash $PROG install prompt
    bash $PROG deps=list
    bash $PROG deps=validate
    bash $PROG deps=install-only
    bash $PROG uninstall
    bash $PROG uninstall prompt

END_USAGE
}

print_err() {
    local msg=$1
    echo -e "\e[31m++++++++++++++++++++++++++++++++++++\e[0m"
    echo -e "\e[31mError: $msg\e[0m"
    echo -e "\e[31m++++++++++++++++++++++++++++++++++++\e[0m"
}

print_warning() {
    local msg=$1
    echo -e "\e[93m++++++++++++++++++++++++++++++++++++\e[0m"
    echo -e "\e[93mWarning: $msg\e[0m"
    echo -e "\e[93m++++++++++++++++++++++++++++++++++++\e[0m"
}

prompt_user() {
    if [[ $PROMPT_USER == 1 ]]; then
        read -rp "$1" option
    else
        option=y
    fi
}

os_release() {
    if [[ ! -r /etc/os-release ]]; then
        print_err "Unsupported OS (/etc/os-release not found)."
        exit 1
    fi

    # shellcheck source=/dev/null
    . /etc/os-release

    DISTRO_NAME=$ID
    DISTRO_VER=$(awk -F= '/^VERSION_ID=/{print $2}' /etc/os-release | tr -d '"')
    DISTRO_MAJOR_VER=${DISTRO_VER%%.*}

    case "$ID" in
    ubuntu|debian)
        PACKAGE_TYPE="deb"
        ;;
    rhel|centos|ol|rocky|almalinux)
        PACKAGE_TYPE="rpm"
        ;;
    *)
        print_err "Graphics is not supported on $ID."
        exit 1
        ;;
    esac

    echo "$GRAPHICS_ACTION graphics for $DISTRO_NAME $DISTRO_VER."
}

# Map the current distro to the graphics bundle directory (component-graphics/<tag>)
get_graphics_distro_tag() {
    case "$DISTRO_NAME" in
    ubuntu)
        echo "ub${DISTRO_MAJOR_VER}"
        ;;
    rhel|centos|ol|rocky|almalinux)
        echo "el${DISTRO_MAJOR_VER}"
        ;;
    *)
        return 1
        ;;
    esac
}

# Root privileges are needed to manage the repository definition and install packages
require_privileges() {
    [[ $(id -u) -eq 0 ]] && return 0

    if ! command -v sudo > /dev/null 2>&1 || ! sudo -v; then
        print_err "Root privileges are required: run as root or as a user with sudo access."
        exit 1
    fi
}

# Locate the bundle for this distro
find_graphics_bundle() {
    if [[ ! -d "$EXTRACT_GRAPHICS_DIR" ]]; then
        print_err "Graphics is not included in this installer."
        exit 1
    fi

    if ! GRAPHICS_TAG=$(get_graphics_distro_tag); then
        print_err "Graphics is not supported on $DISTRO_NAME $DISTRO_VER."
        exit 1
    fi

    GRAPHICS_DIR="$EXTRACT_GRAPHICS_DIR/$GRAPHICS_TAG"
    if [[ ! -d "$GRAPHICS_DIR" ]]; then
        print_err "Graphics is not available for $DISTRO_NAME $DISTRO_VER (no bundle for '$GRAPHICS_TAG')."
        exit 1
    fi

    if [[ -f "$EXTRACT_GRAPHICS_DIR/graphics_version.txt" ]]; then
        echo "Graphics version: $(cat "$EXTRACT_GRAPHICS_DIR/graphics_version.txt")"
    fi
    echo "Graphics bundle: $GRAPHICS_DIR"
}

# True when the bundle was pulled from an unsigned repository (UNSIGNED marker written by the puller)
graphics_bundle_unsigned() {
    [[ -f "$GRAPHICS_DIR/UNSIGNED" ]]
}

warn_bundle_unsigned() {
    print_warning "The graphics bundle is not signed (internal build): package signatures are NOT verified."
}

# Same message for DEB and RPM when the OS package sources could not be refreshed (offline)
warn_sources_not_refreshed() {
    print_warning "Some package sources could not be refreshed (offline?). Using the cached package data: third-party dependencies must already be installed or available from the cache."
}

# True when the saved package manager output shows a verification failure (hash mismatch, bad or
# unknown signature) instead of a network problem
graphics_integrity_failure() {
    cat "$GRAPHICS_TMP_DIR"/*-$$.log 2>/dev/null | grep -qiE \
        'hash sum mismatch|bad signature|no_pubkey|is not signed|couldn.t be verified|gpg check failed|signature verification failed|public key .* not|checksum|does not match|doesn.t match'
}

# Remove the temporary files (and the local tmp directory if empty)
cleanup_graphics_tmp() {
    # $$ is the main script PID, also inside the logging subshell, so the names match
    rm -f "$GRAPHICS_TMP_DIR/apt-update-$$.log" "$GRAPHICS_TMP_DIR/apt-install-$$.log" "$GRAPHICS_TMP_DIR/dnf-install-$$.log"
    rmdir "$GRAPHICS_TMP_DIR" 2>/dev/null
    return 0
}

# Remove only the dnf cache of the bundled repo. Note: "dnf clean all" ignores --enablerepo and
# would wipe the cache of every repository on the system, so remove our cache directories directly.
clean_graphics_repo_cache() {
    $SUDO rm -rf /var/cache/dnf/${GRAPHICS_REPO_ID}-* /var/cache/libdnf5/${GRAPHICS_REPO_ID}-* 2>/dev/null
}

# Remove the temporary repository definition
cleanup_graphics_repo() {
    # Based on what exists on disk (not on a flag): this also runs from the main shell after an
    # interrupt (Ctrl-C), when the logging subshell that created the repo has already been killed.
    local apt_list="/etc/apt/sources.list.d/${GRAPHICS_REPO_ID}.list"
    local yum_repo="/etc/yum.repos.d/${GRAPHICS_REPO_ID}.repo"

    [[ -e "$apt_list" || -e "$GRAPHICS_KEY_FILE_DEB" || -e "$yum_repo" ]] || return 0

    # Remove first, then report (the output pipe may already be closed)
    # No package list refresh: apt ignores lists of sources that are no longer configured, and a
    # full update would need network access and touch every source.
    $SUDO rm -f "$apt_list" "$GRAPHICS_KEY_FILE_DEB" "$yum_repo"
    clean_graphics_repo_cache
    echo "Removed local graphics repository definition."
}

# --- DEB ---

setup_graphics_repo_deb() {
    local key_file="$GRAPHICS_DIR/amdgpu-graphics.gpg"
    local dists_dir="$GRAPHICS_DIR/dists"
    local codename component release_file apt_opt

    if graphics_bundle_unsigned; then
        warn_bundle_unsigned
    elif [[ ! -f "$key_file" ]]; then
        print_err "Graphics repository key not found in the bundle: $key_file"
        return 1
    fi

    # The suite name is the single directory under dists/
    codename=$(find "$dists_dir" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2>/dev/null | head -1)
    # signed: InRelease; unsigned: Release (or InRelease)
    release_file="$dists_dir/$codename/InRelease"
    if graphics_bundle_unsigned && [[ ! -f "$release_file" ]]; then
        release_file="$dists_dir/$codename/Release"
    fi
    if [[ -z "$codename" || ! -f "$release_file" ]]; then
        print_err "Graphics repository metadata not found in the bundle: $dists_dir"
        return 1
    fi

    # The component is the directory that holds the amd64 package index (main in a release repository)
    component=$(find "$dists_dir/$codename" -mindepth 2 -maxdepth 2 -type d -name binary-amd64 -printf '%h\n' 2>/dev/null | head -1)
    component=$(basename "${component:-main}")

    # Apt methods run as the _apt user: if it cannot read the bundle, run them as root instead
    local apt_opts=()
    if command -v runuser > /dev/null 2>&1 && id _apt > /dev/null 2>&1; then
        if ! $SUDO runuser -u _apt -- test -r "$release_file" > /dev/null 2>&1; then
            apt_opts=(-o APT::Sandbox::User=root)
        fi
    fi
    GRAPHICS_APT_OPTS=("${apt_opts[@]}")

    echo "Creating local graphics repository definition (suite: $codename)..."
    if graphics_bundle_unsigned; then
        apt_opt="trusted=yes"
    else
        $SUDO mkdir -p --mode=0755 /etc/apt/keyrings
        $SUDO install -m 0644 "$key_file" "$GRAPHICS_KEY_FILE_DEB" || return 1
        apt_opt="signed-by=${GRAPHICS_KEY_FILE_DEB}"
    fi
    $SUDO tee "/etc/apt/sources.list.d/${GRAPHICS_REPO_ID}.list" > /dev/null <<EOF
deb [arch=amd64 ${apt_opt}] file:${GRAPHICS_DIR} ${codename} ${component}
EOF

    echo "Updating package lists..."
    local update_log update_rc
    mkdir -p "$GRAPHICS_TMP_DIR"
    update_log="$GRAPHICS_TMP_DIR/apt-update-$$.log"
    $SUDO apt-get "${GRAPHICS_APT_OPTS[@]}" -o Acquire::http::Timeout=30 -o Acquire::https::Timeout=30 update 2>&1 | tee "$update_log"
    update_rc=${PIPESTATUS[0]}

    if [[ $update_rc -ne 0 ]] && graphics_integrity_failure; then
        # Signature problem with the bundled repository (not an offline condition): do not retry
        print_err "Package list update failed: the bundled graphics repository could not be verified."
        return 1
    elif [[ $update_rc -ne 0 ]]; then
        # Hard failure: refresh only the bundled repository (cached OS package lists are kept)
        print_warning "Could not refresh all package sources (offline?). Refreshing only the bundled graphics repository."
        if ! $SUDO apt-get "${GRAPHICS_APT_OPTS[@]}" \
                -o Dir::Etc::sourcelist="/etc/apt/sources.list.d/${GRAPHICS_REPO_ID}.list" \
                -o Dir::Etc::sourceparts=- -o APT::Get::List-Cleanup=0 update; then
            print_err "Package list update failed (check the signature of the graphics bundle)."
            return 1
        fi
    elif grep -qE '^(W: Failed to fetch|Err:|W: Some index files failed)' "$update_log"; then
        # apt exits 0 when sources are unreachable and uses the cached lists instead
        warn_sources_not_refreshed
    fi
}

install_graphics_deb() {
    local apt_cmd=(apt-get "${GRAPHICS_APT_OPTS[@]}" install -y)
    [[ $VERBOSE -eq 1 ]] || apt_cmd+=(-q)

    # Keep a copy of the output to tell integrity failures from network failures
    mkdir -p "$GRAPHICS_TMP_DIR"
    $SUDO env DEBIAN_FRONTEND=noninteractive "${apt_cmd[@]}" "$GRAPHICS_PACKAGE" 2>&1 | tee "$GRAPHICS_TMP_DIR/apt-install-$$.log"
    return "${PIPESTATUS[0]}"
}

# --- RPM ---

setup_graphics_repo_rpm() {
    local key_file="$GRAPHICS_DIR/rocm.gpg.key"
    local gpg_lines

    if graphics_bundle_unsigned; then
        warn_bundle_unsigned
        gpg_lines="gpgcheck=0"
    elif [[ ! -f "$key_file" ]]; then
        print_err "Graphics repository key not found in the bundle: $key_file"
        return 1
    else
        gpg_lines="gpgcheck=1
gpgkey=file://${key_file}"
    fi

    if [[ ! -f "$GRAPHICS_DIR/repodata/repomd.xml" ]]; then
        print_err "Graphics repository metadata not found in the bundle: $GRAPHICS_DIR/repodata"
        return 1
    fi

    echo "Creating local graphics repository definition..."
    $SUDO tee "/etc/yum.repos.d/${GRAPHICS_REPO_ID}.repo" > /dev/null <<EOF
[${GRAPHICS_REPO_ID}]
name=AMD Graphics (bundled)
baseurl=file://${GRAPHICS_DIR}
enabled=1
priority=50
${gpg_lines}
EOF

    # Drop any stale cache of the bundled repo (keeps the cache of the OS repositories)
    clean_graphics_repo_cache
}

install_graphics_rpm() {
    # skip_if_unavailable: unreachable OS repositories (offline) do not stop the install when the
    # third-party dependencies are already installed
    local dnf_cmd=(dnf install -y --setopt='*.skip_if_unavailable=1')
    [[ $VERBOSE -eq 1 ]] || dnf_cmd+=(-q)

    # Keep a copy of the output to detect unreachable OS repositories (dnf still succeeds when
    # the dependencies are installed)
    local dnf_log dnf_rc
    mkdir -p "$GRAPHICS_TMP_DIR"
    dnf_log="$GRAPHICS_TMP_DIR/dnf-install-$$.log"

    $SUDO "${dnf_cmd[@]}" "$GRAPHICS_PACKAGE" 2>&1 | tee "$dnf_log"
    dnf_rc=${PIPESTATUS[0]}

    if grep -qE '^(Errors during downloading metadata|Error: Failed to download metadata|Ignoring repositories)' "$dnf_log"; then
        warn_sources_not_refreshed
    fi
    return "$dnf_rc"
}

# RPM: install the third-party dependencies from the OS repositories BEFORE the bundled repository
# is enabled. The AMD RPMs provide the same library names as the OS ones (for example
# libdrm.so.2): with the bundled repository enabled dnf would satisfy the requirements of the OS
# packages (libva, mesa, ...) with the AMD packages, and the OS packages could then not be kept
# when the graphics packages are uninstalled. Best effort: when this cannot run (offline) the
# install goes on as before and dnf resolves everything together.
graphics_prepare_deps_rpm() {
    # rocm-installer.sh sets GRAPHICS_DEPS_INSTALLED=1 when deps=install has just done this
    [[ "${GRAPHICS_DEPS_INSTALLED:-0}" == "1" ]] && return 0

    echo "Installing the third-party dependencies from the OS repositories first..."
    GRAPHICS_RESOLVE_SUDO="$SUDO"
    local rc=0
    graphics_deps install-only || rc=1
    GRAPHICS_RESOLVE_SUDO=""
    if [[ $rc -ne 0 ]]; then
        print_warning "The third-party dependencies could not be installed first (offline?). Continuing: dnf resolves them together with the graphics packages."
    fi
}

install_graphics() {
    echo "=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-="
    echo -e "\e[96mINSTALL Graphics : $DISTRO_NAME $DISTRO_VER\e[0m"
    echo "=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-="

    find_graphics_bundle

    local status=0
    if [[ $PACKAGE_TYPE == "deb" ]]; then
        setup_graphics_repo_deb || status=1
        [[ $status -eq 0 ]] && { install_graphics_deb || status=1; }
    else
        graphics_prepare_deps_rpm
        setup_graphics_repo_rpm || status=1
        [[ $status -eq 0 ]] && { install_graphics_rpm || status=1; }
    fi

    cleanup_graphics_repo
    local integrity=0
    graphics_integrity_failure && integrity=1
    cleanup_graphics_tmp

    if [[ $status -ne 0 ]]; then
        print_err "Graphics installation failed."
        if [[ $integrity -eq 1 ]]; then
            if graphics_bundle_unsigned; then
                echo "The graphics bundle failed verification: it may be corrupted or modified."
            else
                echo "The graphics bundle failed verification: it may be corrupted, modified, or signed with an unexpected key."
            fi
        else
            echo "Note: third-party dependencies are installed from the OS repositories (network access required)."
        fi
        return 1
    fi

    echo -e "\e[32mGraphics installation complete.\e[0m"
}


###### Uninstall ###############################################################

# Only the AMD graphics packages are removed: amdgpu-lib and the packages of the bundle that are
# installed. Third-party packages (installed with deps=install / deps=install-only, or by the
# package manager as dependencies of the AMD packages) are left installed: the ROCm runfile
# install is not registered with the package manager, so a library that looks unused to it may
# still be needed by ROCm.

# True when the package is installed
graphics_pkg_installed() {
    if [[ $PACKAGE_TYPE == "deb" ]]; then
        dpkg-query -W -f='${Status}\n' "$1" 2>/dev/null | grep -q '^install ok installed'
    else
        rpm -q "$1" > /dev/null 2>&1
    fi
}

# Installed version of the graphics package (empty when it is not installed)
graphics_installed_version() {
    graphics_pkg_installed "$GRAPHICS_PACKAGE" || return 0
    if [[ $PACKAGE_TYPE == "deb" ]]; then
        dpkg-query -W -f='${Version}\n' "$GRAPHICS_PACKAGE" 2>/dev/null
    else
        rpm -q --qf '%{EPOCH}:%{VERSION}-%{RELEASE}\n' "$GRAPHICS_PACKAGE" 2>/dev/null | sed 's/^(none)://'
    fi
}

# Names of the packages in the bundle for this distro (nothing when there is no bundle)
graphics_bundle_pkg_names() {
    local tag dir f
    tag=$(get_graphics_distro_tag) || return 0
    dir="$EXTRACT_GRAPHICS_DIR/$tag"
    [[ -d "$dir" ]] || return 0

    if [[ $PACKAGE_TYPE == "deb" ]]; then
        find "$dir/pool" -name '*.deb' 2>/dev/null | while read -r f; do dpkg-deb -f "$f" Package; done
    else
        # the RPMs keep their repository paths (an internal repository uses subdirectories)
        find "$dir" -name '*.rpm' -print0 2>/dev/null | xargs -0 -r rpm -qp --qf '%{name}\n' 2>/dev/null
    fi | sort -u
}

# Print the names of $2... that are not in the list $1 (one name per line)
graphics_not_in() {
    local list=$1 p
    shift
    for p in "$@"; do
        grep -qxF -- "$p" <<< "$list" || echo "$p"
    done
}

# Refuse when other installed packages depend on the ones to remove (the package manager would
# remove them too). $1 = the packages that would be removed, one per line; $2... = what the
# package manager says it would remove.
graphics_refuse_dependents() {
    local pkgs=$1 extra
    shift
    mapfile -t extra < <(graphics_not_in "$pkgs" "$@")
    if [[ ${#extra[@]} -gt 0 ]]; then
        print_err "Removing the graphics packages would also remove other installed packages: ${extra[*]}"
        echo "Remove those packages first (with the package manager), then uninstall graphics again."
        return 1
    fi
    return 0
}

# DEB: remove the AMD packages ($@)
uninstall_graphics_deb() {
    local apt_cmd=(apt-get remove -y --purge)
    [[ $VERBOSE -eq 1 ]] || apt_cmd+=(-q)
    local -a would=()
    local p

    # Packages that depend on these would be removed with them: refuse instead.
    # (The simulation lists the packages as "Purg <name>" with --purge, "Remv <name>" without.)
    mapfile -t would < <(apt-get -s remove --purge "$@" 2>/dev/null | awk '/^(Remv|Purg) /{print $2}')
    for p in "${!would[@]}"; do would[p]=${would[p]%%:*}; done
    graphics_refuse_dependents "$(printf '%s\n' "$@")" "${would[@]}" || return 1

    $SUDO env DEBIAN_FRONTEND=noninteractive "${apt_cmd[@]}" "$@"
}

# RPM: remove the AMD packages ($@). dnf is told not to remove "unneeded dependencies".
uninstall_graphics_rpm() {
    local dnf_cmd=(dnf remove -y --setopt=clean_requirements_on_remove=False)
    [[ $VERBOSE -eq 1 ]] || dnf_cmd+=(-q)
    local test_out dep
    local -a needed_by=()

    # Packages that depend on these would be removed with them: refuse instead.
    # "rpm -e --test" only checks (nothing is removed) and names the installed packages that need
    # them ("<capability> is needed by (installed) <name-version-release.arch>").
    local test_out line cap name pkgs
    local -a needed_by=() caps=()
    pkgs=$(printf '%s\n' "$@")
    test_out=$($SUDO rpm -e --test "$@" 2>&1)
    while IFS= read -r line; do
        [[ "$line" == *"is needed by (installed) "* ]] || continue
        name=$(rpm -q --qf '%{name}\n' "${line##*(installed) }" 2>/dev/null | head -1)
        grep -qxF -- "$name" <<< "$pkgs" && continue      # removed together: fine
        cap=$(sed 's/^[[:space:]]*//; s/ is needed by .*//' <<< "$line")
        needed_by+=("$name")
        caps+=("$cap")
    done <<< "$test_out"
    if [[ ${#needed_by[@]} -gt 0 ]]; then
        mapfile -t needed_by < <(printf '%s\n' "${needed_by[@]}" | sort -u)
        graphics_refuse_dependents "$pkgs" "${needed_by[@]}"
        echo "They need: $(printf '%s\n' "${caps[@]}" | sort -u | tr '\n' ' ')"
        echo "(libraries that the AMD packages provide: install the OS packages that provide them, or remove the packages listed above)"
        return 1
    fi

    $SUDO "${dnf_cmd[@]}" "$@"
}

uninstall_graphics() {
    echo "=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-="
    echo -e "\e[95mUNINSTALL Graphics : $DISTRO_NAME $DISTRO_VER\e[0m"
    echo "=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-="

    local inst_ver bundle_ver=""
    inst_ver=$(graphics_installed_version)
    if [[ -z "$inst_ver" ]]; then
        print_err "Graphics is not installed ($GRAPHICS_PACKAGE package not found)."
        echo "Please install graphics using the Runfile installer."
        echo "Usage: bash $PROG install"
        return 1
    fi

    [[ -f "$EXTRACT_GRAPHICS_DIR/graphics_version.txt" ]] && bundle_ver=$(cat "$EXTRACT_GRAPHICS_DIR/graphics_version.txt")
    echo "Installed graphics ($GRAPHICS_PACKAGE) version $inst_ver"
    if [[ -n "$bundle_ver" ]]; then
        echo "Runfile graphics version $bundle_ver"
        if [[ "$inst_ver" != *"$bundle_ver"* ]]; then
            print_warning "The installed graphics version does not match the graphics version of this installer. Uninstalling the installed packages anyway."
        fi
    fi

    # The AMD packages to remove: amdgpu-lib and the installed packages of the bundle
    local -a to_remove=("$GRAPHICS_PACKAGE")
    local p have_bundle=0
    while read -r p; do
        [[ -n "$p" ]] || continue
        have_bundle=1
        [[ "$p" == "$GRAPHICS_PACKAGE" ]] && continue
        graphics_pkg_installed "$p" && to_remove+=("$p")
    done < <(graphics_bundle_pkg_names)
    if [[ $have_bundle -eq 0 ]]; then
        print_warning "The graphics bundle is not included in this installer: only $GRAPHICS_PACKAGE is removed, the other AMD graphics packages stay installed."
    fi

    echo "Uninstalling graphics packages: ${to_remove[*]}"
    local status=0
    if [[ $PACKAGE_TYPE == "deb" ]]; then
        uninstall_graphics_deb "${to_remove[@]}" || status=1
    else
        uninstall_graphics_rpm "${to_remove[@]}" || status=1
    fi

    # Everything that was to be removed must be gone
    if [[ $status -eq 0 ]]; then
        local -a left=()
        for p in "${to_remove[@]}"; do
            graphics_pkg_installed "$p" && left+=("$p")
        done
        if [[ ${#left[@]} -gt 0 ]]; then
            print_err "Graphics packages are still installed: ${left[*]}"
            status=1
        fi
    fi

    if [[ $status -ne 0 ]]; then
        print_err "Graphics uninstallation failed."
        return 1
    fi

    echo -e "\e[95mUNINSTALL Graphics Components. Complete.\e[0m"
    echo -e "\e[32mGraphics uninstallation complete.\e[0m"
    if [[ $PACKAGE_TYPE == "deb" ]]; then
        echo "Note: third-party packages are left installed (apt-get autoremove removes the ones that are no longer needed)."
    else
        echo "Note: third-party packages are left installed (dnf autoremove removes the ones that are no longer needed)."
    fi
}


###### Dependencies (third-party packages, computed at install time) ###########

# The bundle only contains the AMD packages. The third-party (OS) packages they depend on are
# worked out here, at install time, from the metadata that is inside the bundle and the package
# manager of the system being installed on. Direct dependencies only; the package manager
# resolves anything deeper when it installs them.
#   list         = the third-party packages the graphics packages require
#   validate     = the ones that are not installed
#   install-only = install the missing ones (network access to the OS repositories is required)
# With out=<file>, one package per line is written to <file> (list: required, validate: missing)
# and the number of packages checked is written to <file>.total.

GRAPHICS_DEPS_MODE=""
GRAPHICS_DEPS_OUT=""

# --- DEB ---

# Print the third-party direct dependencies, one per line (alternatives as "a | b")
graphics_deps_list_deb() {
    local index line elem alt name k in_bundle entry
    local -A bundle=()
    local -a depends=() elems=() parts=() alts=()

    index=$(find "$GRAPHICS_DIR/dists" -path '*/binary-amd64/Packages.gz' 2>/dev/null | head -1)
    if [[ -z "$index" ]]; then
        print_err "The package index was not found in the graphics bundle."
        return 1
    fi

    # The index describes the whole AMD repository: only packages whose file is in the bundle count.
    # One line per package: "package<US>file<US>Provides<US>Depends+Pre-Depends", where <US> is the
    # unit separator character (not whitespace, so empty fields are kept)
    # (names provided by a bundle package, e.g. libllvm-amdgpu, are satisfied by the bundle too)
    local pkg file prov dep p
    local -a provided=()
    while IFS=$'\037' read -r pkg file prov dep; do
        if [[ -f "$GRAPHICS_DIR/$file" ]]; then
            bundle["$pkg"]=1
            [[ -n "$dep" ]] && depends+=("$dep")
            IFS=',' read -ra provided <<< "$prov"
            for p in "${provided[@]}"; do
                p="${p%%(*}"
                p="${p//[[:space:]]/}"
                [[ -n "$p" ]] && bundle["$p"]=1
            done
        fi
    done < <(zcat "$index" | awk 'BEGIN { RS = "" } {
        n = split($0, L, "\n"); pkg = ""; file = ""; dep = ""; prov = ""
        for (i = 1; i <= n; i++) {
            if (L[i] ~ /^Package: /) pkg = substr(L[i], 10)
            else if (L[i] ~ /^Filename: /) file = substr(L[i], 11)
            else if (L[i] ~ /^Provides: /) prov = substr(L[i], 11)
            else if (L[i] ~ /^(Pre-)?Depends: /) { t = L[i]; sub(/^[A-Za-z-]+: /, "", t); dep = (dep == "" ? t : dep ", " t) }
        }
        if (pkg != "" && file != "") print pkg "\037" file "\037" prov "\037" dep
    }')

    if [[ ${#bundle[@]} -eq 0 ]]; then
        print_err "No packages from the package index were found in the graphics bundle."
        return 1
    fi

    for line in "${depends[@]}"; do
        IFS=',' read -ra elems <<< "$line"
        for elem in "${elems[@]}"; do
            alts=()
            in_bundle=0
            IFS='|' read -ra parts <<< "$elem"
            for alt in "${parts[@]}"; do
                name="${alt%%(*}"           # drop the version constraint
                name="${name//[[:space:]]/}"
                name="${name%%:*}"          # drop the architecture qualifier (:any)
                [[ -z "$name" ]] && continue
                [[ -n "${bundle[$name]:-}" ]] && in_bundle=1
                alts+=("$name")
            done
            # satisfied by the bundle itself (or empty): not a third-party dependency
            if [[ $in_bundle -eq 1 || ${#alts[@]} -eq 0 ]]; then
                continue
            fi
            entry="${alts[0]}"
            for ((k = 1; k < ${#alts[@]}; k++)); do
                entry+=" | ${alts[k]}"
            done
            echo "$entry"
        done
    done | sort -u
}

# Names provided by installed packages (virtual packages), one per line, built once
GRAPHICS_PROVIDES_CACHE=""

graphics_installed_provides_deb() {
    if [[ -z "$GRAPHICS_PROVIDES_CACHE" ]]; then
        GRAPHICS_PROVIDES_CACHE=$'\n'"$(dpkg-query -W -f='${db:Status-Status} ${Provides}\n' 2>/dev/null \
            | awk '$1 == "installed" { $1 = ""; print }' | tr ',' '\n' \
            | sed -E 's/\(.*\)//; s/[[:space:]]//g' | sort -u)"$'\n'
    fi
}

# True when one of the alternatives ("a | b") is installed (or provided by an installed package)
graphics_dep_installed_deb() {
    local -a alts=()
    local alt name out
    IFS='|' read -ra alts <<< "$1"

    graphics_installed_provides_deb
    for alt in "${alts[@]}"; do
        name="${alt//[[:space:]]/}"
        if [[ "$GRAPHICS_PROVIDES_CACHE" == *$'\n'"$name"$'\n'* ]]; then
            return 0
        fi
    done

    for alt in "${alts[@]}"; do
        name="${alt//[[:space:]]/}"
        if [[ "$(dpkg-query -W -f='${db:Status-Status}' "$name" 2>/dev/null)" == "installed" ]]; then
            return 0
        fi
    done

    # virtual packages: let apt decide (nothing to install = satisfied)
    for alt in "${alts[@]}"; do
        name="${alt//[[:space:]]/}"
        if out=$(apt-get -s install "$name" 2>/dev/null) && ! grep -q '^Inst ' <<< "$out"; then
            return 0
        fi
    done
    return 1
}

# Print the package to install for an entry: the first alternative that has an install candidate
graphics_dep_pick_deb() {
    local -a alts=()
    local alt name
    IFS='|' read -ra alts <<< "$1"

    for alt in "${alts[@]}"; do
        name="${alt//[[:space:]]/}"
        if apt-cache policy "$name" 2>/dev/null | grep -E '^ *Candidate:' | grep -qv '(none)'; then
            echo "$name"
            return 0
        fi
    done
    echo "${alts[0]//[[:space:]]/}"
}

# --- RPM ---

# Set to "$SUDO" while the resolve is part of an install (privileges are available then); empty for
# list/validate, which must not ask for a password. The repoquery may need privileges: on RHEL the
# repositories use root-only entitlement certificates.
GRAPHICS_RESOLVE_SUDO=""

# Print "capability<TAB>package" for every requirement of the bundle packages that the bundle
# does not provide, with the package resolved from the repositories of this system
graphics_deps_resolve_rpm() {
    local c n cand pkg
    local -A bundle_pkgs=() bundle_provides=() candidates=()
    local -a rpms=() need=()
    # the RPMs keep their repository paths (an internal repository uses subdirectories)
    mapfile -d '' -t rpms < <(find "$GRAPHICS_DIR" -name '*.rpm' -print0 2>/dev/null)

    if [[ ${#rpms[@]} -eq 0 ]]; then
        print_err "No packages were found in the graphics bundle." >&2
        return 1
    fi

    while IFS= read -r n; do
        [[ -n "$n" ]] && bundle_pkgs["$n"]=1
    done < <(rpm -qp --qf '%{name}\n' "${rpms[@]}" 2>/dev/null)

    while IFS= read -r c; do
        [[ -n "$c" ]] && bundle_provides["$c"]=1
    done < <(rpm -qp --provides "${rpms[@]}" 2>/dev/null | sed -E 's/[[:space:]]+[<>=].*$//')

    # requirements that the bundle does not satisfy (skip rpmlib, config, file and rich dependencies)
    while IFS= read -r c; do
        [[ -z "$c" ]] && continue
        [[ -n "${bundle_provides[$c]:-}" || -n "${bundle_pkgs[$c]:-}" ]] && continue
        need+=("$c")
    done < <(rpm -qp --requires "${rpms[@]}" 2>/dev/null | sed -E 's/[[:space:]]+[<>=].*$//' \
                | sort -u | grep -v -e '^rpmlib(' -e '^config(' -e '^/' -e '^(')

    if [[ ${#need[@]} -eq 0 ]]; then
        return 0
    fi

    # which packages provide them: one query for all, "name, provides..., @@END@@" blocks
    # (--whatprovides takes ONE comma separated list: further arguments would be taken as package names)
    local out errf caps
    caps=$(IFS=','; echo "${need[*]}")
    errf=$(mktemp)
    if ! out=$($GRAPHICS_RESOLVE_SUDO dnf -q --setopt='*.skip_if_unavailable=1' repoquery \
            --repofrompath="amdgraphics-deps,file://$GRAPHICS_DIR" --setopt="amdgraphics-deps.gpgcheck=0" \
            --whatprovides "$caps" --qf '%{name}\n%{provides}\n@@END@@' 2>"$errf") || [[ -z "$out" ]]; then
        [[ -s "$errf" ]] && sed 's/^/dnf: /' "$errf" >&2
        rm -f "$errf"
        print_err "Unable to resolve the graphics dependencies: the package repository metadata is not available." >&2
        echo "Check the network access to the OS package repositories (or refresh them) and try again." >&2
        return 1
    fi

    rm -f "$errf"
    while IFS=$'\t' read -r c cand; do
        [[ -n "$c" ]] && candidates["$c"]="$cand"
    done < <(awk -v caps="$(printf '%s\n' "${need[@]}")" '
        BEGIN { n = split(caps, A, "\n"); for (i = 1; i <= n; i++) want[A[i]] = 1; name = "" }
        /^@@END@@$/ { name = ""; next }
        name == "" && NF { name = $1; next }
        {
            m = split($0, T, /[ \t,]+/)
            for (i = 1; i <= m; i++) {
                if ((T[i] in want) && !((T[i] SUBSEP name) in seen)) {
                    seen[T[i], name] = 1
                    cand[T[i]] = (T[i] in cand ? cand[T[i]] "," : "") name
                }
            }
        }
        END { for (p in cand) print p "\t" cand[p] }' <<< "$out")

    for c in "${need[@]}"; do
        if [[ -z "${candidates[$c]:-}" ]]; then
            # nothing provides it: keep the capability itself (dnf can still install by capability)
            printf '%s\t%s\n' "$c" "$c"
            continue
        fi
        pkg=""
        # prefer a provider that is already installed, otherwise the first one
        IFS=',' read -ra cands <<< "${candidates[$c]}"
        for cand in "${cands[@]}"; do
            [[ -n "${bundle_pkgs[$cand]:-}" ]] && continue
            if rpm -q "$cand" > /dev/null 2>&1; then
                pkg="$cand"
                break
            fi
        done
        if [[ -z "$pkg" ]]; then
            for cand in "${cands[@]}"; do
                [[ -n "${bundle_pkgs[$cand]:-}" ]] && continue
                pkg="$cand"
                break
            done
        fi
        [[ -n "$pkg" ]] && printf '%s\t%s\n' "$c" "$pkg"
    done
}

# --- common ---

graphics_deps_write_out() {
    # graphics_deps_write_out <total checked> <package>...
    local total="$1"
    shift
    [[ -z "$GRAPHICS_DEPS_OUT" ]] && return 0
    if [[ $# -gt 0 ]]; then
        printf '%s\n' "$@" | sort -u > "$GRAPHICS_DEPS_OUT"
    else
        : > "$GRAPHICS_DEPS_OUT"
    fi
    echo "$total" > "${GRAPHICS_DEPS_OUT}.total"
}

graphics_deps() {
    local mode="$1"
    local -a entries=() missing=() install_names=()
    local entry name cap pkg
    local -A pkg_missing=() pkg_seen=()

    find_graphics_bundle

    echo "------------------------------------"
    echo "Graphics dependencies ($mode): $DISTRO_NAME $DISTRO_VER"

    if [[ $PACKAGE_TYPE == "deb" ]]; then
        mapfile -t entries < <(graphics_deps_list_deb)
        if [[ ${#entries[@]} -eq 0 || -z "${entries[0]}" ]]; then
            print_err "The graphics dependencies could not be determined from the bundle."
            return 1
        fi

        if [[ "$mode" == "list" ]]; then
            [[ -z "$GRAPHICS_DEPS_OUT" ]] && printf '%s\n' "${entries[@]}"
            graphics_deps_write_out "${#entries[@]}" "${entries[@]}"
            return 0
        fi

        for entry in "${entries[@]}"; do
            if graphics_dep_installed_deb "$entry"; then
                echo -e "$entry : \e[32mINSTALLED\e[0m"
            else
                echo -e "$entry : \e[31mNOT INSTALLED\e[0m"
                missing+=("$entry")
            fi
        done
        echo "Graphics dependencies: ${#missing[@]} of ${#entries[@]} packages require install."

        if [[ "$mode" == "validate" ]]; then
            graphics_deps_write_out "${#entries[@]}" "${missing[@]}"
            return 0
        fi

        # install-only
        if [[ ${#missing[@]} -eq 0 ]]; then
            echo "All graphics dependencies are installed."
            return 0
        fi
        echo "Updating package lists..."
        $SUDO apt-get -o Acquire::http::Timeout=30 -o Acquire::https::Timeout=30 update > /dev/null 2>&1 \
            || print_warning "Could not refresh all package sources. Using the cached package lists."
        for entry in "${missing[@]}"; do
            install_names+=("$(graphics_dep_pick_deb "$entry")")
        done
        echo "Installing: ${install_names[*]}"
        $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y "${install_names[@]}" || return 1
    else
        local -a pairs=()
        local resolved
        # the resolve step prints its own error (to stderr) and returns non-zero when it fails
        resolved=$(graphics_deps_resolve_rpm) || return 1
        mapfile -t pairs <<< "$resolved"
        if [[ ${#pairs[@]} -eq 0 || -z "${pairs[0]}" ]]; then
            print_err "The graphics dependencies could not be determined."
            return 1
        fi

        local -a all_pkgs=()
        for entry in "${pairs[@]}"; do
            cap="${entry%%$'\t'*}"
            pkg="${entry#*$'\t'}"
            if [[ -z "${pkg_seen[$pkg]:-}" ]]; then
                pkg_seen["$pkg"]=1
                all_pkgs+=("$pkg")
            fi
            if [[ "$mode" != "list" ]] && ! rpm -q --whatprovides "$cap" > /dev/null 2>&1; then
                pkg_missing["$pkg"]=1
            fi
        done

        # sorted, so the validate listing is in the same order as the list
        mapfile -t all_pkgs < <(printf '%s\n' "${all_pkgs[@]}" | sort -u)

        if [[ "$mode" == "list" ]]; then
            [[ -z "$GRAPHICS_DEPS_OUT" ]] && printf '%s\n' "${all_pkgs[@]}"
            graphics_deps_write_out "${#all_pkgs[@]}" "${all_pkgs[@]}"
            return 0
        fi

        for pkg in "${all_pkgs[@]}"; do
            if [[ -n "${pkg_missing[$pkg]:-}" ]]; then
                echo -e "$pkg : \e[31mNOT INSTALLED\e[0m"
                missing+=("$pkg")
            else
                echo -e "$pkg : \e[32mINSTALLED\e[0m"
            fi
        done
        echo "Graphics dependencies: ${#missing[@]} of ${#all_pkgs[@]} packages require install."

        if [[ "$mode" == "validate" ]]; then
            graphics_deps_write_out "${#all_pkgs[@]}" "${missing[@]}"
            return 0
        fi

        # install-only
        if [[ ${#missing[@]} -eq 0 ]]; then
            echo "All graphics dependencies are installed."
            return 0
        fi
        echo "Installing: ${missing[*]}"
        $SUDO dnf install -y --setopt='*.skip_if_unavailable=1' "${missing[@]}" || return 1
    fi

    echo -e "\e[32mGraphics dependencies installed.\e[0m"
}

###### Main ####################################################################

COMMAND=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        install)
            COMMAND="install"
            shift
            ;;
        check)
            COMMAND="check"
            shift
            ;;
        uninstall)
            COMMAND="uninstall"
            shift
            ;;
        deps=*)
            GRAPHICS_DEPS_MODE="${1#*=}"
            case "$GRAPHICS_DEPS_MODE" in
                list|validate|install-only) COMMAND="deps" ;;
                *)
                    echo "Invalid deps argument: $GRAPHICS_DEPS_MODE"
                    COMMAND="help"
                    ;;
            esac
            shift
            ;;
        out=*)
            GRAPHICS_DEPS_OUT="${1#*=}"
            shift
            ;;
        help|--help|-h)
            COMMAND="help"
            shift
            ;;
        prompt)
            PROMPT_USER=1
            shift
            ;;
        verbose)
            VERBOSE=1
            shift
            ;;
        *)
            echo "Unknown argument: $1"
            COMMAND="help"
            shift
            ;;
    esac
done

[[ -z "$COMMAND" ]] && COMMAND="help"

case "$COMMAND" in
    install)
        mkdir -p "$GRAPHICS_INSTALLER_LOG_DIR"
        os_release
        require_privileges

        prompt_user "Start graphics installation (y/n): "
        if [[ $option != "Y" && $option != "y" ]]; then
            echo "Installation cancelled."
            exit 0
        fi

        # Cleanup runs in the main shell on exit, Ctrl-C or termination (the logging pipeline
        # subshell is killed by Ctrl-C together with tee, so it cannot do the cleanup itself)
        trap 'cleanup_graphics_repo; cleanup_graphics_tmp' EXIT
        trap 'exit 130' INT
        trap 'exit 143' TERM

        set -o pipefail
        install_graphics 2>&1 | tee -a "$GRAPHICS_INSTALLER_CURRENT_LOG"
        status=${PIPESTATUS[0]}

        echo "Installer log stored in: $GRAPHICS_INSTALLER_CURRENT_LOG"
        exit "$status"
        ;;
    uninstall)
        mkdir -p "$GRAPHICS_INSTALLER_LOG_DIR"
        GRAPHICS_ACTION="Uninstalling"
        os_release
        require_privileges

        prompt_user "Start graphics uninstallation (y/n): "
        if [[ $option != "Y" && $option != "y" ]]; then
            echo "Uninstallation cancelled."
            exit 0
        fi

        trap 'exit 130' INT
        trap 'exit 143' TERM

        set -o pipefail
        uninstall_graphics 2>&1 | tee -a "$GRAPHICS_INSTALLER_CURRENT_LOG"
        status=${PIPESTATUS[0]}

        echo "Installer log stored in: $GRAPHICS_INSTALLER_CURRENT_LOG"
        exit "$status"
        ;;
    deps)
        mkdir -p "$GRAPHICS_INSTALLER_LOG_DIR"
        os_release
        [[ "$GRAPHICS_DEPS_MODE" == "install-only" ]] && require_privileges

        set -o pipefail
        graphics_deps "$GRAPHICS_DEPS_MODE" 2>&1 | tee -a "$GRAPHICS_INSTALLER_CURRENT_LOG"
        status=${PIPESTATUS[0]}

        echo "Installer log stored in: $GRAPHICS_INSTALLER_CURRENT_LOG"
        exit "$status"
        ;;
    check)
        # No changes to the system: only verify that a bundle exists for this distro
        os_release
        find_graphics_bundle
        echo "Graphics bundle available."
        exit 0
        ;;
    help)
        usage
        exit 0
        ;;
esac
