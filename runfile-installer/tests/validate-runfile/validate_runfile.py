#!/usr/bin/env python3
"""Validate the file structure of a ROCm runfile installer."""

import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request

CHUNK_SIZE = 1024 * 1024
REQUEST_TIMEOUT = 30


def parse_gfx_list(value):
    """Split a comma and/or whitespace delimited string into a list of gfx names."""
    gfx_list = [gfx for gfx in value.split(",") if gfx.strip()]
    gfx_list.append("base")
    return gfx_list


# some content-gfxXYZ.tar.xz files have one .tar.gz file for multiple architectures
# eg content-gfx110x.tar.xz for gfx1010, gfx1101,gfx1102,gfx1103.
# This function maps the latter with the former to get list of content files to check for validity.
def get_content_gfx_list(gfx_list: list) -> list:
    """Some gfx archs such gfx1100,gfx1101,gfx1102 or gfx1030,gfx1031,gfx1032 use the same artifacts so their contents are grouped under content-gfx110x.tar.xz and content-gfx103x.tar.xz respectively.
    This function maps the gfx_list user passes to their actual content-gfxXYZ.tar.xz file names and returns it as a set.

    """
    gfx_groups = ["gfx94", "gfx103", "gfx110", "gfx101", "gfx115", "gfx117", "gfx120"]
    gfx_list_set = set(gfx_list)
    gfx_already_mapped = set()

    # List of gfx archs to search for content files content-gfxXYZ.tar.xz
    mapped_gfx_list = set()

    for group_gfx in gfx_groups:
        group_gfx_with_x = f"{group_gfx}x"
        for gfx in gfx_list:
            # Eg matches gfx942 with gfx94 and then adds gfx94x to mapped_gfx_list
            if re.match(rf"^{group_gfx}\d$", gfx):
                mapped_gfx_list.add(group_gfx_with_x)
                gfx_already_mapped.add(gfx)

    remaining_gfx = gfx_list_set - gfx_already_mapped

    mapped_gfx_list.update(remaining_gfx)

    return list(mapped_gfx_list)


def is_url(value: str) -> bool:
    return urllib.parse.urlparse(value).scheme in ("http", "https")


def url_exists(url: str) -> bool:
    """Return True if the URL responds successfully (HEAD, falling back to GET)."""
    for method in ("HEAD", "GET"):
        request = urllib.request.Request(url, method=method)
        try:
            with urllib.request.urlopen(request, timeout=REQUEST_TIMEOUT) as response:
                return 200 <= response.status < 300
        except urllib.error.HTTPError as err:
            if method == "HEAD" and err.code in (403, 405, 501):
                continue
            print(
                f"ERROR: URL check failed: HTTP {err.code} {err.reason}: {url}",
                file=sys.stderr,
            )
            return False
        except urllib.error.URLError as err:
            print(f"ERROR: URL check failed: {err.reason}: {url}", file=sys.stderr)
            return False
    return False


def download(url: str) -> str:
    """Download the URL into a new temporary directory and return the file path."""
    filename = os.path.basename(urllib.parse.urlparse(url).path)
    if not filename:
        filename = "rocm-installer.run"

    download_dir = tempfile.mkdtemp(prefix="runfile-validate-")
    dest = os.path.join(download_dir, filename)

    print(f"Downloading {url} -> {dest}")
    try:
        with urllib.request.urlopen(url, timeout=REQUEST_TIMEOUT) as response, open(
            dest, "wb"
        ) as out:
            shutil.copyfileobj(response, out, CHUNK_SIZE)
    except (urllib.error.URLError, OSError) as err:
        print(f"ERROR: download failed: {err}", file=sys.stderr)
        shutil.rmtree(download_dir, ignore_errors=True)
        sys.exit(1)

    return dest


def resolve_runfile(runfile_url: str) -> str:
    """Return a local path for the runfile_url, downloading it first if it is a URL."""
    if is_url(runfile_url):
        if not url_exists(runfile_url):
            print(f"ERROR: runfile URL does not exist: {runfile_url}", file=sys.stderr)
            sys.exit(1)
        return download(runfile_url)

    path = os.path.abspath(os.path.expanduser(runfile_url))
    if not os.path.isfile(path):
        print(f"ERROR: runfile not found: {path}", file=sys.stderr)
        sys.exit(1)
    return path


def extract_runfile(runfile_path: str) -> str:
    """Run 'bash <runfile> noexec' in a new empty directory and return the extracted rocm-installer path."""
    extract_dir = tempfile.mkdtemp(prefix="runfile-extract-")
    print(f"Extracting {runfile_path} -> {extract_dir}")

    result = subprocess.run(
        ["bash", runfile_path, "noexec"], cwd=extract_dir, check=False
    )
    if result.returncode != 0:
        print(
            f"ERROR: extraction failed with exit code {result.returncode}",
            file=sys.stderr,
        )
        sys.exit(1)

    content_path = os.path.join(extract_dir, "rocm-installer")
    if not os.path.isdir(content_path):
        print(f"ERROR: extraction did not produce {content_path}", file=sys.stderr)
        sys.exit(1)
    return content_path


def resolve_content_path(content_path: str) -> str:
    path = os.path.abspath(os.path.expanduser(content_path))
    if not os.path.isdir(path):
        print(
            f"ERROR: content path not found or not a directory: {path}", file=sys.stderr
        )
        sys.exit(1)
    return path


def parse_args(argv=None):
    parser = argparse.ArgumentParser(
        description="Validate the file structure of a ROCm runfile installer.",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="""\
examples:
  # Validate a runfile already downloaded locally (extracts it first)
  %(prog)s ~/rocm-installer-10.4.0.run --gfx-list gfx906,gfx103x,gfx950,gfx115x,gfx120x,gfx900,gfx94x,gfx908,gfx1250,gfx101x,gfx90a,gfx117x,gfx90c

  # Validate a runfile from a URL (downloads, then extracts)
  %(prog)s https://nightly.repo.amd.com/rocm/core/linux-installers/rocm-installer-10.4.0.run --gfx-list "gfx942,gfx950"

  # Validate a runfile you already extracted with 'bash <runfile> noexec'
  %(prog)s --content-path ~/rocm-installer --gfx-list "gfx942,gfx1100"
""",
    )

    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument(
        "runfile",
        nargs="?",
        help="Path or URL (http/https) of the runfile installer (.run). URLs are downloaded, "
        "then extracted with 'bash <runfile> noexec'",
    )
    source.add_argument(
        "--content-path",
        help="Path to a directory where the runfile was already extracted "
        "(the 'rocm-installer' directory created by 'bash <runfile> noexec')",
    )
    parser.add_argument(
        "--gfx-list",
        type=parse_gfx_list,
        default=[],
        help="Comma-delimited list of gfx architectures the runfile is expected to contain "
        "(e.g. 'gfx942,gfx1100,gfx1201')",
    )
    return parser.parse_args(argv)


from pathlib import Path


def _verify_content_file(file_path: str) -> bool:
    """Returns True if file located in file_path exists and is valid, returns False otherwise.

    Validity test:

        1. File must exit
        2. File size must be > 0 bytes
    """
    is_valid = True
    content_file = Path(file_path)

    if content_file.exists():
        content_file_stats = content_file.stat()
        if content_file_stats.st_size == 0:
            print(
                f"ERROR: Content file {content_file} size is 0 bytes but should he higher!"
            )
            is_valid = False
    else:
        print(f"ERROR: Content file {content_file} does not exist but it should")
        is_valid = False

    # if is_valid:
    #     print("File valid!")

    return is_valid


# 3 validate_runfile.py --content-path rocm-installer --gfx-list gfx906,gfx103x,gfx950,gfx115x,gfx120x,gfx900,gfx94x,gfx908,gfx1250,gfx101x,gfx90a,gfx117x,gfx90c
# Verifies the .tar.gz files for ROCm and amdgpu
def verify_content_files(gfx_list: list, content_path: str) -> bool:
    """Maps gfx architectures in gfx_list according to how content for each arch is stored.
    Some archs like gfx1100,gfx1101,gfx1102 or gfx1030,gfx1031,gfx1032 use the same content file for multiple archs.
    Function then goes through the mapped_gfx_list and validates the content-gfxXYZ.tar.xz files for each arch.

    Returns True if they're all valid, returns False
    """
    is_valid = True

    mapped_gfx_list = get_content_gfx_list(gfx_list=gfx_list)

    # Validate ROCm content files
    for gfx in mapped_gfx_list:
        file_path = f"{content_path}/component-rocm/content-{gfx}.tar.xz"
        print(f"Checking file {file_path}")
        if not _verify_content_file(file_path):
            is_valid = False

    # Validate amdgpu content file
    if not _verify_content_file(
        f"{content_path}/component-amdgpu/content-amdgpu.tar.xz"
    ):
        is_valid = False

    return is_valid


def verify_required_deps_deb(gfx_list: list, content_path: str) -> bool:
    """Checks if required_deps.txt files for deb are valid for all gfx archs in gfx_list.
    Returns True if all valid, returns False otherwise.
    """
    is_valid = True
    print("Validating required_deps.txt files for deb packages")
    for gfx in gfx_list:
        if not _verify_content_file(
            f"{content_path}/component-rocm-deb/deps/{gfx}/required_deps.txt"
        ):
            is_valid = False

    print("Finished validating required_deps.txt files for deb packages")

    return is_valid


def verify_required_deps_rpm(gfx_list: list, content_path: str) -> bool:
    """Checks if required_deps.txt files for rpm are valid for all gfx archs in gfx_list.
    Returns True if all valid, returns False otherwise.
    """

    is_valid = True
    print("Validating required_deps.txt files for rpm packages")
    for gfx in gfx_list:
        if not _verify_content_file(
            f"{content_path}/component-rocm/deps/{gfx}/required_deps.txt"
        ):
            is_valid = False

    print("Finished validating required_deps.txt files for rpm packages")

    return is_valid


def verify_required_deps_amdgpu(distro_list: list, content_path: str) -> bool:
    """Checks if required_deps.txt files for amdgpu are valid for all distros in distro_list.
    Returns True if all valid, returns False otherwise.
    """

    is_valid = True
    print("Validating required_deps.txt files for amdgpu packages")
    for distro in distro_list:
        if not _verify_content_file(
            f"{content_path}/component-amdgpu/deps/{distro}/required_deps.txt"
        ):
            is_valid = False

    print("Finished validating required_deps.txt files for amdgpu packages")

    return is_valid


def verify_required_deps(gfx_list: list, distro_list: list, content_path: str) -> bool:
    """Validates required_deps.txt file for ROCm for deb and rpm packages for each gfx arch in gfx_list.
    Validates required_deps.txt for amdgpu for distros in distro_list.
    Returns True if all files are valid. Return False otherwise.
    """
    is_valid = True

    # Validate ROCm deps
    if not verify_required_deps_deb(gfx_list=gfx_list, content_path=content_path):
        is_valid = False

    if not verify_required_deps_rpm(gfx_list=gfx_list, content_path=content_path):
        is_valid = False

    # Validate amdgpu deps
    if not verify_required_deps_amdgpu(
        distro_list=distro_list, content_path=content_path
    ):
        is_valid = False

    return is_valid


def main(argv=None):
    args = parse_args(argv)
    if args.content_path:
        content_path = resolve_content_path(args.content_path)
    else:
        content_path = extract_runfile(resolve_runfile(args.runfile))

    print(f"Content path: {content_path}")
    print(f"Expected gfx list: {args.gfx_list}")

    amdgpu_distro_list = [
        "sle15",
        "sle16",
        "ub22",
        "ub24",
        "ub26",
        "el8",
        "el9",
        "el10",
    ]
    is_valid = True
    if not verify_content_files(gfx_list=args.gfx_list, content_path=content_path):
        is_valid = False

    if not verify_required_deps(
        gfx_list=args.gfx_list,
        amdgpu_distro_list=amdgpu_distro_list,
        content_path=content_path,
    ):
        is_valid = False

    return is_valid


if __name__ == "__main__":
    sys.exit(main())
