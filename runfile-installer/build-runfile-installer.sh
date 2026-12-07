#!/bin/bash

# #############################################################################
# Copyright (C) 2026 Advanced Micro Devices, Inc. All rights reserved.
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

# This script orchestrates the full ROCm runfile installer build process by:
# 1. Calling setup-installer.sh to pull packages from AMD repositories
# 2. Calling build-installer.sh to extract packages and build the .run file

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_INSTALLER_DIR="$SCRIPT_DIR/build-installer"

# Arguments to pass to each script
SETUP_ARGS=()
BUILD_ARGS=()

# Phase control flags
SKIP_SETUP=0
SKIP_BUILD=0

# Test package control flag
BUILD_WITH_TESTS="no"

# Build tag and run ID (captured from pulltag and pullrunid)
# Note: These may be pre-set by config files, so only initialize if not already set
PULL_TAG="${PULL_TAG:-}"
PULL_RUNID="${PULL_RUNID:-}"
BUILD_NAME="${BUILD_NAME:-}"
BUILD_RUNID="${BUILD_RUNID:-}"
BUILD_WORKFLOW_NUM="${BUILD_WORKFLOW_NUM:-}"

###### Functions ###############################################################

usage() {
cat <<END_USAGE
Usage: $0 [options]

This script performs a complete ROCm runfile installer build:
  1. Pull packages from AMD repositories (setup-installer.sh)
  2. Extract packages and build .run file (build-installer.sh)

[General Options]:
    config=<file>         = Load configuration from file (command-line args override config).
                            Preset configs available in build-installer/config/ directory:
                            - config/nightly.config
                            - config/nightly-multiarch.config
                            - config/prerelease.config
                            - config/stable.config
                            - config/release.config
                            - config/dev.config
                            Config file sets both setup and build variables.
    test                  = Build with test packages (loads config/test-packages.config).
                            Use this to include test packages in the installer.
                            Example: config=config/nightly.config test

[Setup Options] - Passed to setup-installer.sh:
    rocm                  = Setup only ROCm packages (skip AMDGPU).
    amdgpu                = Setup only AMDGPU packages (skip ROCm).

    graphics              = Include the graphics (amdgpu-lib) bundle. Default for full builds;
                            skipped for rocm-only or amdgpu-only builds unless specified.
    nographics            = Do not include the graphics (amdgpu-lib) bundle.

    amdgpu-mode=all       = Setup AMDGPU packages for all supported distributions (default).
    amdgpu-mode=single    = Setup AMDGPU packages for current distro only.

    rocm-mode=native      = Pull DEB packages using native OS (default).
    rocm-mode=chroot      = Pull DEB packages using Ubuntu chroot (for RPM-based OS).
    rocm-archs=<archs>    = Set GPU architectures to pull (e.g., gfx94x,gfx950).
                            Default: gfx900,gfx906,gfx908,gfx90a,gfx90c,gfx942,gfx950,gfx1010,gfx1011,gfx1012,gfx1030,gfx1031,gfx1032,gfx1033,gfx1034,gfx1035,gfx1036,gfx1100,gfx1101,gfx1102,gfx1103,gfx1150,gfx1151,gfx1152,gfx1153,gfx1170,gfx1171,gfx1200,gfx1201,gfx1250
                            Legacy (ROCm < 7.12): gfx90x,gfx94x,gfx950,gfx110x,gfx1150,gfx1151,gfx120x

    pull=<release-type>   = Pull ROCm packages from specified repository (required).
                            Valid types: dev, nightly, nightly-singlearch, nightly-multiarch, prerelease, stable, release, release-singlearch
    pulltag=<tag>         = Set ROCm build tag (required for all builds).
                            - dev/nightly: Valid build date (YYYYMMDD format, e.g., 20260123)
                            - prerelease: RC tag (e.g., rc0, rc1, rc2)
                            - stable: Version number or "stable" (e.g., 10.0.0, stable)
                            - release: "release" or version number
    pullrunid=<runid>     = Set ROCm component build run ID (required for all builds).
                            Examples: pullrunid=21274498502 (nightly/dev), pullrunid=21843385957 (prerelease), pullrunid=10.0.0 (stable), pullrunid=1 (release)
    pullrocmver=<version> = Set ROCm version for package names (e.g., 7.12, 7.11).
    pullgraphics=<format> = Set graphics (Mesa/amdgpu-lib) config and version.
                            Required to include graphics: if not set here or in the config, graphics is not included.
                            Formats:
                            - release,<version>              : pullgraphics=release,26.17
                            - config,<path>,<buildnum>       : pullgraphics=config,/path/to/templates,2428522
    pullamdgpu=<format>   = Set AMDGPU config and version (required when pulling AMDGPU).
                            Formats:
                            - release,<version>              : pullamdgpu=release,31.10
                            - config,<path>,<buildnum>       : pullamdgpu=config,/path/to/templates,2307534
    pullpkg=<package>     = Set base package name with optional type prefix (default: amdrocm-core-sdk).
                            Syntax: pullpkg=[type:]<package>
                            - arch:<package> = Architecture-specific (has -gfxXYZ suffix, default)
                              Example: pullpkg=arch:amdrocm-core-sdk or pullpkg=amdrocm-core-sdk
                            - base:<package> = Base package (no -gfxXYZ suffix)
                              Example: pullpkg=base:amdrocm-amdsmi
    pullpkgextra=<pkgs>   = Add extra packages (comma-separated) with optional type prefix.
                            Syntax: pullpkgextra=[type:]pkg1,[type:]pkg2
                            - arch:<package> = Architecture-specific (has -gfxXYZ suffix, default)
                            - base:<package> = Base package (no -gfxXYZ suffix)
                            Example: pullpkgextra=arch:amdrocm-opencl,base:amdrocm-llvm
    pullpkgforce=<pkgs>   = Force pull packages without dependency resolution (comma-separated).
                            Use for packages with missing system dependencies (e.g., FFTW for test packages).
                            Syntax: pullpkgforce=[type:]pkg1,[type:]pkg2
                            Example: pullpkgforce=amdrocm-fft-test,amdrocm-blas-test

[Build Options] - Passed to build-installer.sh:
    noextract             = Disable package extraction.
    norocm                = Disable ROCm package extraction.
    noamdgpu              = Disable AMDGPU package extraction.
    noextractcontent      = Disable package extraction content (deps and scriptlets only).
    noextractcontentdeb   = Disable DEB content extraction (deps and scriptlets only, for debugging).
    extractcontentdeb     = Enable DEB content extraction (deps, scriptlets, and content, for debugging).
    contentlist           = List all files extracted to content directories.
    norunfile             = Disable makeself build of installer runfile.
    nogui                 = Disable GUI building.
    runfileonly           = Build only the .run file (implies noextract, nogui, nocompress).
                            Use this when only installer scripts changed.
    noautodeps            = Disable automatic dependency resolution for RPM packages.
    buildname=<name>      = Set a name for the build (default: local).
    buildrunid=<id>       = Set the Runfile build run ID (default: 1).
    buildworkflow=<num>   = Set the build workflow number (default: 1).
    mscomp=<mode>         = Makeself compression (build speed vs file size):
                            hybrid     = XZ-9 everything (slowest, ~50-55%, embedded xz, universal) [RECOMMENDED]
                            hybriddev  = XZ-3 everything (fast, ~70-75%, embedded xz, universal)
                            dev        = Pigz -6 (5-6x faster, ~105%, universal)
                            normal     = Gzip -9 (slow, baseline, universal)
                            nocomp     = No compression (debugging only, ~2000%)

[Script Options]:
    help                  = Display this help information.
    skip-setup            = Skip package setup/pull phase (only run build).
    skip-build            = Skip build phase (only run setup/pull).

Examples:
    # Using preset configs (recommended)
    $0 config=config/nightly.config                           # Nightly build (production, no tests)
    $0 config=config/nightly.config test                      # Nightly build with test packages
    $0 config=config/dev.config                               # Dev build (7.12.0, gfx110x only)
    $0 config=config/prerelease.config                        # Prerelease RC0 (7.11.0, hybrid)
    $0 config=config/release.config                           # Release build (7.11.0, hybrid)

    # Basic builds
    $0                                                        # Default build (both ROCm and AMDGPU)
    $0 rocm                                                   # ROCm only build
    $0 amdgpu amdgpu-mode=single pullamdgpu=release,31.10     # AMDGPU for current distro only

    # Pull from specific builds (with actual values from preset configs)
    $0 pull=nightly pulltag=20260602 pullrunid=26796219223 pullrocmver=7.14.0        # Nightly singlearch (coarse GPUs)
    $0 pull=nightly-multiarch pulltag=20260731 pullrunid=30593152899 pullrocmver=10.1.0  # Nightly multiarch (fine-grained GPUs)
    $0 pull=nightly pulltag=20260602 pullrunid=26796219223 pullrocmver=7.14.0 pullgraphics=release,26.20  # With custom graphics version
    $0 pull=nightly-singlearch pulltag=20260304 pullrunid=22655273671 pullrocmver=7.12.0  # Nightly singlearch (explicit)
    $0 pull=dev pulltag=20260219 pullrunid=22188089855 pullrocmver=7.12.0            # Dev
    $0 pull=prerelease pulltag=rc2 pullrunid=21843385957 pullrocmver=7.11.0          # Prerelease RC2
    $0 pull=stable pulltag=10.0.0 pullrunid=10.0.0 pullrocmver=10.0.0                # Stable
    $0 pull=release pulltag=release pullrunid=1 pullrocmver=7.11.0                   # Release

    # GPU architectures
    $0 rocm-archs=gfx110x,gfx94x                              # Specific GPU architectures
    $0 rocm-archs=gfx110x                                     # Single GPU architecture

    # AMDGPU configuration
    $0 pullamdgpu=release,31.10                              # AMDGPU release 31.10
    $0 pullamdgpu=config,/home/amd/amdgpu-templates,2307534  # AMDGPU custom config

    # Custom packages
    $0 pullpkg=arch:amdrocm-core                              # Custom main package
    $0 pullpkgextra=arch:amdrocm-opencl,base:amdrocm-llvm     # Add extra packages

    # Build options
    $0 nogui                                                  # Build without GUI
    $0 norunfile                                              # Pull and extract only (no .run file)
    $0 mscomp=hybriddev                                       # Use fast compression (xz-3)
    $0 runfileonly                                            # Rebuild only .run file (when scripts changed)

    # Build phases
    $0 skip-build                                             # Only pull packages
    $0 skip-setup                                             # Only build (packages already pulled)
    $0 runfileonly                                            # Only rebuild .run file (fast, auto-skips setup)
END_USAGE
}

###### Main script #############################################################

# Record start time
SCRIPT_START_TIME=$(date +%s)

# Logging: capture all console output to a log file (not for help)
case " $* " in
    *" help "*|*" -h "*|*" --help "*) ;;
    *)
        BUILD_RUNFILE_LOGS_DIR="$SCRIPT_DIR/logs"
        mkdir -p "${BUILD_RUNFILE_LOGS_DIR}"
        BUILD_RUNFILE_CURRENT_LOG="${BUILD_RUNFILE_LOGS_DIR}/build-runfile_$(date +%Y%m%d-%H%M%S).log"
        exec > >(tee -a "${BUILD_RUNFILE_CURRENT_LOG}") 2>&1
        echo "Started: $(date)  Host: $(hostname)  User: $(id -un)"
        echo "Command: $0 $*"
        echo "Full build log: ${BUILD_RUNFILE_CURRENT_LOG}"
        trap 'echo "Full build log stored in: ${BUILD_RUNFILE_CURRENT_LOG}"' EXIT
        ;;
esac

echo ==============================
echo ROCM RUNFILE INSTALLER BUILDER
echo ==============================

# Verify build-installer directory exists
if [ ! -d "$BUILD_INSTALLER_DIR" ]; then
    echo -e "\e[31mERROR: build-installer directory not found at: $BUILD_INSTALLER_DIR\e[0m"
    exit 1
fi

# Source config file if provided (before parsing other args so they can override)
for arg in "$@"; do
    case "$arg" in
        config=*)
            CONFIG_FILE="${arg#*=}"
            # Make path relative to build-installer directory if not absolute
            if [[ "$CONFIG_FILE" != /* ]]; then
                CONFIG_FILE="$BUILD_INSTALLER_DIR/$CONFIG_FILE"
            fi

            if [[ ! -f "$CONFIG_FILE" ]]; then
                echo -e "\e[31mERROR: Config file not found: $CONFIG_FILE\e[0m"
                exit 1
            fi

            if [[ ! -r "$CONFIG_FILE" ]]; then
                echo -e "\e[31mERROR: Config file not readable: $CONFIG_FILE\e[0m"
                exit 1
            fi

            echo "Loading configuration from: $CONFIG_FILE"
            # shellcheck source=/dev/null
            source "$CONFIG_FILE"

            # Map config variables to script variables for use in this script
            # (Child scripts will source the config themselves and get these directly)
            PULL_TAG="${PULL_CONFIG_TAG:-}"
            PULL_RUNID="${PULL_CONFIG_RUNID:-}"

            echo "Configuration loaded. Command-line arguments will override config values."
            echo ""
            break
            ;;
    esac
done

# Function to determine appropriate test config based on release type
determine_test_config() {
    local release_type="${PULL_CONFIG_RELEASE_TYPE:-}"
    local test_config=""

    if [[ -z "$release_type" ]]; then
        echo -e "\e[31mERROR: Cannot determine test config - PULL_CONFIG_RELEASE_TYPE is not set.\e[0m" >&2
        echo -e "\e[31mPlease specify a config file with 'config=' argument.\e[0m" >&2
        exit 1
    fi

    # Map release type to test config
    case "$release_type" in
        nightly|nightly-multiarch|prerelease|rc|dev|stable)
            test_config="$BUILD_INSTALLER_DIR/config/${release_type}-test.config"
            ;;
        nightly-singlearch|release|release-singlearch)
            echo -e "\e[31mERROR: Test packages are not available for $release_type builds.\e[0m" >&2
            exit 1
            ;;
        *)
            echo -e "\e[31mERROR: No test config defined for release type: $release_type\e[0m" >&2
            echo -e "\e[31mPlease create: $BUILD_INSTALLER_DIR/config/${release_type}-test.config\e[0m" >&2
            exit 1
            ;;
    esac

    echo "$test_config"
}

# Check for 'test' argument and load test packages config
for arg in "$@"; do
    case "$arg" in
        test)
            BUILD_WITH_TESTS="yes"

            # Determine appropriate test config based on release type
            TEST_PACKAGES_CONFIG=$(determine_test_config)

            if [[ ! -f "$TEST_PACKAGES_CONFIG" ]]; then
                echo -e "\e[31mERROR: Test packages config not found: $TEST_PACKAGES_CONFIG\e[0m"
                exit 1
            fi

            echo "Loading test packages from: $TEST_PACKAGES_CONFIG"
            # shellcheck source=/dev/null
            source "$TEST_PACKAGES_CONFIG"

            echo "Test packages loaded: ${PULL_CONFIG_PKG_EXTRA[*]}"
            echo ""
            break
            ;;
    esac
done

# Parse arguments and categorize them
while (($#)); do
    case "$1" in
    config=*)
        # Forward to both setup and build scripts so they can source it too
        SETUP_ARGS+=("$1")
        BUILD_ARGS+=("$1")
        shift
        ;;
    test)
        # Already processed above, pass to child scripts
        SETUP_ARGS+=("$1")
        BUILD_ARGS+=("$1")
        shift
        ;;
    help)
        usage
        exit 0
        ;;
    skip-setup)
        SKIP_SETUP=1
        shift
        ;;
    skip-build)
        SKIP_BUILD=1
        shift
        ;;
    # Setup-specific arguments
    rocm|amdgpu|graphics)
        SETUP_ARGS+=("$1")
        shift
        ;;
    nographics)
        SETUP_ARGS+=("$1")
        BUILD_ARGS+=("$1")
        shift
        ;;
    pulltag=*)
        PULL_TAG="${1#*=}"
        SETUP_ARGS+=("$1")
        shift
        ;;
    pullrunid=*)
        PULL_RUNID="${1#*=}"
        SETUP_ARGS+=("$1")
        shift
        ;;
    buildname=*)
        BUILD_NAME="${1#*=}"
        BUILD_ARGS+=("$1")
        shift
        ;;
    buildrunid=*)
        BUILD_RUNID="${1#*=}"
        BUILD_ARGS+=("$1")
        shift
        ;;
    buildworkflow=*)
        BUILD_WORKFLOW_NUM="${1#*=}"
        BUILD_ARGS+=("$1")
        shift
        ;;
    amdgpu-mode=*|rocm-mode=*|rocm-archs=*|pull=*|pullrocmver=*|pullgraphics=*|pullpkg=*|pullpkgextra=*|pullpkgforce=*|pullrocmpkgver=*|pullamdgpu=*)
        SETUP_ARGS+=("$1")
        shift
        ;;
    runfileonly)
        # runfileonly implies skip-setup (no need to pull packages)
        SKIP_SETUP=1
        BUILD_ARGS+=("$1")
        shift
        ;;
    # Build-specific arguments
    noextract|norocm|noamdgpu|noextractcontent|noextractcontentdeb|extractcontentdeb|contentlist|norunfile|nogui|noautodeps|mscomp=*)
        BUILD_ARGS+=("$1")
        shift
        ;;
    *)
        echo -e "\e[31mERROR: Unknown option: $1\e[0m"
        echo ""
        usage
        exit 1
        ;;
    esac
done

# Auto-configure build arguments based on setup arguments
# If rocm specified without amdgpu, disable AMDGPU extraction in build
if [[ " ${SETUP_ARGS[*]} " =~ " rocm " ]] && [[ ! " ${SETUP_ARGS[*]} " =~ " amdgpu " ]]; then
    # User specified only rocm, so disable AMDGPU extraction in build unless explicitly enabled
    if [[ ! " ${BUILD_ARGS[*]} " =~ " noamdgpu " ]]; then
        BUILD_ARGS+=("noamdgpu")
        echo "Auto-added 'noamdgpu' to build args (rocm-only build)"
    fi
fi

# If amdgpu specified without rocm, disable ROCm extraction in build
if [[ " ${SETUP_ARGS[*]} " =~ " amdgpu " ]] && [[ ! " ${SETUP_ARGS[*]} " =~ " rocm " ]]; then
    # User specified only amdgpu, so disable ROCm extraction in build unless explicitly enabled
    if [[ ! " ${BUILD_ARGS[*]} " =~ " norocm " ]]; then
        BUILD_ARGS+=("norocm")
        echo "Auto-added 'norocm' to build args (amdgpu-only build)"
    fi
fi

# Single-component builds (rocm-only or amdgpu-only) skip graphics unless 'graphics' was given
HAS_ROCM_ARG=0; HAS_AMDGPU_ARG=0
[[ " ${SETUP_ARGS[*]} " =~ " rocm " ]] && HAS_ROCM_ARG=1
[[ " ${SETUP_ARGS[*]} " =~ " amdgpu " ]] && HAS_AMDGPU_ARG=1
if [[ $HAS_ROCM_ARG -ne $HAS_AMDGPU_ARG ]] && [[ ! " ${SETUP_ARGS[*]} " =~ " graphics " ]]; then
    if [[ ! " ${BUILD_ARGS[*]} " =~ " nographics " ]]; then
        BUILD_ARGS+=("nographics")
        echo "Auto-added 'nographics' to build args (single-component build)"
    fi
fi
# Verify at least one phase is enabled
if [ $SKIP_SETUP -eq 1 ] && [ $SKIP_BUILD -eq 1 ]; then
    echo -e "\e[31mERROR: Cannot skip both setup and build phases!\e[0m"
    echo "Use 'help' to see usage information."
    exit 1
fi

# Display general configuration
echo "Configuration:"
echo "  Script Directory:   $SCRIPT_DIR"
echo "  Build Scripts Dir:  $BUILD_INSTALLER_DIR"
echo "  Skip Setup Phase:   $([ $SKIP_SETUP -eq 1 ] && echo "Yes" || echo "No")"
echo "  Skip Build Phase:   $([ $SKIP_BUILD -eq 1 ] && echo "Yes" || echo "No")"
echo "  Build with Tests:   $BUILD_WITH_TESTS"
echo ""

# Change to build-installer directory
cd "$BUILD_INSTALLER_DIR" || {
    echo -e "\e[31mERROR: Failed to change to build-installer directory\e[0m"
    exit 1
}

###### Phase 1: Setup and Pull Packages ########################################

if [ $SKIP_SETUP -eq 0 ]; then
    echo ""
    echo "------------------------------------------------------------------------"
    echo "Phase 1: Setup and Pull Packages"
    echo "------------------------------------------------------------------------"
    echo ""

    echo "Setup Configuration:"
    echo "  Setup Arguments: ${SETUP_ARGS[*]:-<none>}"
    echo ""

    echo "Running: ./setup-installer.sh ${SETUP_ARGS[*]}"
    echo ""

    ./setup-installer.sh "${SETUP_ARGS[@]}"
    SETUP_EXIT_CODE=$?

    if [ $SETUP_EXIT_CODE -ne 0 ]; then
        echo ""
        echo -e "\e[31m----------------------------------------\e[0m"
        echo -e "\e[31mERROR: Package setup/pull failed!\e[0m"
        echo -e "\e[31mExit code: $SETUP_EXIT_CODE\e[0m"
        echo -e "\e[31m----------------------------------------\e[0m"
        exit $SETUP_EXIT_CODE
    fi

    echo ""
    echo -e "\e[32mPhase 1 Complete: Packages pulled successfully\e[0m"
else
    echo ""
    echo "------------------------------------------------------------------------"
    echo "Phase 1: Skipped (skip-setup specified)"
    echo "------------------------------------------------------------------------"
    echo ""
fi

###### Phase 2: Build Installer ################################################

if [ $SKIP_BUILD -eq 0 ]; then
    echo ""
    echo "------------------------------------------------------------------------"
    echo "Phase 2: Extract Packages and Build Runfile"
    echo "------------------------------------------------------------------------"
    echo ""

    # Construct and pass buildpullinfo from PULL_TAG and PULL_RUNID
    if [ -n "$PULL_TAG" ] && [ -n "$PULL_RUNID" ]; then
        BUILD_ARGS+=("buildpullinfo=$PULL_TAG-$PULL_RUNID")
    fi

    echo "Build Configuration:"
    echo "  Build Arguments: ${BUILD_ARGS[*]:-<none>}"
    echo ""

    echo "Running: ./build-installer.sh ${BUILD_ARGS[*]}"
    echo ""

    ./build-installer.sh "${BUILD_ARGS[@]}"
    BUILD_EXIT_CODE=$?

    if [ $BUILD_EXIT_CODE -ne 0 ]; then
        echo ""
        echo -e "\e[31m----------------------------------------\e[0m"
        echo -e "\e[31mERROR: Installer build failed!\e[0m"
        echo -e "\e[31mExit code: $BUILD_EXIT_CODE\e[0m"
        echo -e "\e[31m----------------------------------------\e[0m"
        exit $BUILD_EXIT_CODE
    fi

    echo ""
    echo -e "\e[32mPhase 2 Complete: Installer built successfully\e[0m"
else
    echo ""
    echo "------------------------------------------------------------------------"
    echo "Phase 2: Skipped (skip-build specified)"
    echo "------------------------------------------------------------------------"
    echo ""
fi

###### Complete ################################################################

# Calculate total build time
SCRIPT_END_TIME=$(date +%s)
SCRIPT_ELAPSED=$((SCRIPT_END_TIME - SCRIPT_START_TIME))

# Convert seconds to hours, minutes, seconds
SCRIPT_HOURS=$((SCRIPT_ELAPSED / 3600))
SCRIPT_MINUTES=$(((SCRIPT_ELAPSED % 3600) / 60))
SCRIPT_SECONDS=$((SCRIPT_ELAPSED % 60))

echo ""
echo "------------------------------------------------------------------------"
echo "Build Pipeline Complete!"
echo "------------------------------------------------------------------------"
echo ""

echo -e "\e[32mAll phases completed successfully!\e[0m"
echo ""
echo -e "\e[36mTotal Time: ${SCRIPT_HOURS}h ${SCRIPT_MINUTES}m ${SCRIPT_SECONDS}s (${SCRIPT_ELAPSED} seconds)\e[0m"

# Display output information if build was run
if [ $SKIP_BUILD -eq 0 ]; then
    echo ""
    echo "Output Location: $SCRIPT_DIR/build/"
    if [ -d "$SCRIPT_DIR/build" ]; then
        echo "Runfile(s):"
        ls -lh "$SCRIPT_DIR/build"/*.run 2>/dev/null || echo "  (No .run files found)"
    fi
fi

exit 0
