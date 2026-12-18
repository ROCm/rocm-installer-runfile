#!/usr/bin/env python3
program_description = """Validate the file structure of a ROCm runfile installer.

Expects gfx_list to be given by the user.
content_path is path to where runfile installer contents are untarred. Default value is $(pwd)/rocm-installer.

Checks for existence of file and checks if size > 0 bytes

For each gfx in gfx_list:
    Validate [content_path]/component-rocm-deb/deps/[gfx]/required_deps.txt
    Validate [content_path]/component-rocm/deps/[gfx]/required_deps.txt

For each distro in amdgpu_distro_list:
    Validate file [content_path]/component-amdgpu/deps/[distro]/required_deps.txt

For each mapped_gfx in mapped_gfx_list:
    Validate file [content_path]/component-rocm/content-gfxXYZ.tar.xz

If user passes --test flag, then validate the content files for the test packages.

For each mapped_gfx in mapped_gfx_list:
    Validate file [content_path]/component-rocm/tests-gfxXYZ.tar.xz

"""

import argparse
import os
import re
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

from pathlib import Path

CHUNK_SIZE = 1024 * 1024
REQUEST_TIMEOUT = 30

# Files and directories created by this script (downloaded runfile and extraction dir), removed only with --cleanup.
CREATED_PATHS = []


def version_key(value: str) -> list:
    """Do a version sort on gfx arch e.g. gfx90a < gfx900 < gfx1010.

    Splits the string into text and number pieces and converts the number pieces to ints:
        "gfx1010" -> ["gfx", 1010, ""]
        "gfx90a"  -> ["gfx", 90, "a"]
    Python compares these lists piece by piece, so 90 < 1010 even though "1010" < "90" as text.
    """
    # Cut the string at every run of digits.
    #   "gfx90a" -> ["gfx", "90", "a"]
    # Digit pieces always sit at odd positions (1, 3, 5, ...). That means when two keys are
    # compared, text is always compared with text and numbers with numbers, never str with int.
    pieces = re.split(r"(\d+)", value)

    key = []
    for piece in pieces:
        if piece.isdigit():
            key.append(int(piece))
        else:
            key.append(piece)
    return key


def is_url(value: str) -> bool:
    """Return True if value is an http or https URL."""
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


def format_size(num_bytes: float) -> str:
    """Format a byte count as a readable string, e.g. 1536 -> '1.5 KB'."""
    for unit in ("B", "KB", "MB", "GB"):
        if num_bytes < 1024 or unit == "GB":
            return f"{num_bytes:.1f} {unit}"
        num_bytes /= 1024


def print_progress(downloaded: int, total: int, elapsed: float, interactive: bool):
    """Print download percent, sizes and speed; rewrites a single line when run in a terminal."""
    speed = downloaded / elapsed if elapsed > 0 else 0
    if total:
        message = (
            f"  {downloaded / total:6.1%}  {format_size(downloaded)} / {format_size(total)}"
            f"  {format_size(speed)}/s"
        )
    else:
        message = f"  {format_size(downloaded)}  {format_size(speed)}/s"

    if interactive:
        print(f"\r{message}", end="", flush=True)
    else:
        print(message, flush=True)


def download(url: str) -> str:
    """Download the URL into the current directory and return the file path."""
    filename = os.path.basename(urllib.parse.urlparse(url).path)
    if not filename:
        filename = "rocm-installer.run"

    dest = os.path.join(os.getcwd(), filename)
    partial = dest + ".part"
    if os.path.exists(dest):
        print(
            f"ERROR: {dest} already exists. Remove it or pass it as a local path instead.",
            file=sys.stderr,
        )
        sys.exit(1)

    print(f"Downloading {url} -> {dest}")
    try:
        with urllib.request.urlopen(url, timeout=REQUEST_TIMEOUT) as response, open(
            partial, "wb"
        ) as out:
            total = int(response.headers.get("Content-Length") or 0)
            downloaded = 0
            start = last_print = time.monotonic()
            interactive = sys.stdout.isatty()
            interval = 0.5 if interactive else 10

            while True:
                chunk = response.read(CHUNK_SIZE)
                if not chunk:
                    break
                out.write(chunk)
                downloaded += len(chunk)

                now = time.monotonic()
                if now - last_print >= interval:
                    last_print = now
                    print_progress(downloaded, total, now - start, interactive)

            print_progress(downloaded, total, time.monotonic() - start, interactive)
            print()
        os.replace(partial, dest)
    except (urllib.error.URLError, OSError) as err:
        print()
        print(f"ERROR: download failed: {err}", file=sys.stderr)
        if os.path.exists(partial):
            os.remove(partial)
        sys.exit(1)

    CREATED_PATHS.append(dest)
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
    """Run 'bash <runfile> noexec' in the current directory and return the extracted rocm-installer path."""
    content_path = os.path.join(os.getcwd(), "rocm-installer")
    if os.path.exists(content_path):
        print(
            f"ERROR: {content_path} already exists. Remove it or use --content-path instead.",
            file=sys.stderr,
        )
        sys.exit(1)

    CREATED_PATHS.append(content_path)
    print(f"Extracting {runfile_path} -> {content_path}")

    result = subprocess.run(["bash", runfile_path, "noexec"], check=False)
    if result.returncode != 0:
        print(
            f"ERROR: extraction failed with exit code {result.returncode}",
            file=sys.stderr,
        )
        sys.exit(1)

    if not os.path.isdir(content_path):
        print(f"ERROR: extraction did not produce {content_path}", file=sys.stderr)
        sys.exit(1)
    return content_path


def resolve_content_path(content_path: str) -> str:
    """Return the absolute path of an already-extracted rocm-installer directory; exit with an error if it is not a directory."""
    path = os.path.abspath(os.path.expanduser(content_path))
    if not os.path.isdir(path):
        print(
            f"ERROR: content path not found or not a directory: {path}", file=sys.stderr
        )
        sys.exit(1)
    return path


def cleanup_created_paths():
    """Delete the files and directories this script created (listed in CREATED_PATHS)."""
    for path in CREATED_PATHS:
        print(f"Removing {path}")
        if os.path.isdir(path):
            shutil.rmtree(path, ignore_errors=True)
        elif os.path.exists(path):
            os.remove(path)


def parse_gfx_list(value: str) -> list:
    """Split a string delimited by commas.

    Eg.

    value: gfx942,gfx1100,gfx1030
    gfx_list: ['gfx942','gfx1100','gfx1030']
    """

    gfx_list = set()
    for gfx in value.split(","):
        gfx = gfx.strip()
        if gfx:
            gfx_list.add(gfx)

    if not gfx_list:
        raise argparse.ArgumentTypeError("must contain at least one gfx architecture")
    return gfx_list


def get_content_gfx_list(gfx_list: list) -> list:
    """Some gfx archs such gfx1100,gfx1101,gfx1102 or gfx1030,gfx1031,gfx1032 use the same artifacts so their contents are grouped under content-gfx110x.tar.xz and content-gfx103x.tar.xz respectively.
    This function maps the gfx_list user passes to their actual content-gfxXYZ.tar.xz file names and returns it as a set.

    Eg.
    gfx_list: gfx90a,gfx1012,gfx1030,gfx1031,gfx1032,gfx1100,gfx1101,gfx1102,gfx1103
    mapped_gfx_list: gfx90a,gfx101x,gfx110x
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

    return sorted(mapped_gfx_list, key=version_key)


def _validate_file(file_path: str) -> bool:
    """Returns True if file located in file_path exists and is valid, returns False otherwise.

    Validity test:

        1. File must exit
        2. File size must be > 0 bytes
    """
    is_valid = True
    content_file = Path(file_path)

    print(f"Validating file {file_path}")
    if content_file.exists():
        content_file_stats = content_file.stat()
        if content_file_stats.st_size == 0:
            print(
                f"ERROR: Content file {content_file} size is 0 bytes which means file is empty when it shouldn't be!"
            )
            is_valid = False
    else:
        print(f"ERROR: Content file {content_file} does not exist!")
        is_valid = False

    return is_valid


def validate_content_files(
    gfx_list: list, content_path: str, is_test_packages: bool
) -> bool:
    """Maps gfx architectures in gfx_list according to how content for each arch is stored.
    Some archs like gfx1100,gfx1101,gfx1102 or gfx1030,gfx1031,gfx1032 use the same content file for multiple archs.
    Function then goes through the mapped_gfx_list and validates the content-gfxXYZ.tar.xz files for each arch.

    Returns True if they're all valid, returns False
    """
    is_valid = True

    mapped_gfx_list = get_content_gfx_list(gfx_list=gfx_list)
    print(
        f"\nExpected mapped gfx list for content file validation: {",".join(mapped_gfx_list)}\n"
    )

    # Validate ROCm content files
    for gfx in mapped_gfx_list:
        file_path = f"{content_path}/component-rocm/content-{gfx}.tar.xz"
        if not _validate_file(file_path):
            is_valid = False

    # Validate amdgpu content file
    amdgpu_file_path = f"{content_path}/component-amdgpu/content-amdgpu.tar.xz"
    if not _validate_file(amdgpu_file_path):
        is_valid = False

    if is_test_packages:
        for gfx in mapped_gfx_list:
            file_path = f"{content_path}/component-rocm/tests-{gfx}.tar.xz"
            if not _validate_file(file_path):
                is_valid = False

    return is_valid


def validate_required_deps_deb(gfx_list: list, content_path: str) -> bool:
    """Checks if required_deps.txt files for deb are valid for all gfx archs in gfx_list.
    Returns True if all valid, returns False otherwise.
    """

    is_valid = True
    print("\nValidating required_deps.txt files for deb packages")
    for gfx in gfx_list:
        required_deps_file_path = (
            f"{content_path}/component-rocm-deb/deps/{gfx}/required_deps.txt"
        )
        if not _validate_file(required_deps_file_path):
            is_valid = False

    print("Finished validating required_deps.txt files for deb packages")

    return is_valid


def validate_required_deps_rpm(gfx_list: list, content_path: str) -> bool:
    """Checks if required_deps.txt files for rpm are valid for all gfx archs in gfx_list.
    Returns True if all valid, returns False otherwise.
    """

    is_valid = True
    print("\nValidating required_deps.txt files for rpm packages")
    for gfx in gfx_list:
        required_deps_file_path = (
            f"{content_path}/component-rocm/deps/{gfx}/required_deps.txt"
        )
        if not _validate_file(required_deps_file_path):
            is_valid = False

    print("Finished validating required_deps.txt files for rpm packages")

    return is_valid


def validate_required_deps_amdgpu(distro_list: list, content_path: str) -> bool:
    """Checks if required_deps.txt files for amdgpu are valid for all distros in distro_list.
    Returns True if all valid, returns False otherwise.
    """

    is_valid = True
    print("\nValidating required_deps.txt files for amdgpu packages")
    for distro in distro_list:
        required_deps_file_path = (
            f"{content_path}/component-amdgpu/deps/{distro}/required_deps.txt"
        )
        if not _validate_file(required_deps_file_path):
            is_valid = False

    print("Finished validating required_deps.txt files for amdgpu packages")

    return is_valid


def validate_required_deps(
    gfx_list: list, distro_list: list, content_path: str
) -> bool:
    """Validates required_deps.txt file for ROCm for deb and rpm packages for each gfx arch in gfx_list.
    Validates required_deps.txt for amdgpu for distros in distro_list.
    Returns True if all files are valid. Return False otherwise.
    """

    is_valid = True

    # Validate ROCm deps
    if not validate_required_deps_deb(gfx_list=gfx_list, content_path=content_path):
        is_valid = False

    if not validate_required_deps_rpm(gfx_list=gfx_list, content_path=content_path):
        is_valid = False

    # Validate amdgpu deps
    if not validate_required_deps_amdgpu(
        distro_list=distro_list, content_path=content_path
    ):
        is_valid = False

    return is_valid


def parse_args(argv=None):
    """Parse and validate command-line arguments."""
    parser = argparse.ArgumentParser(
        description=program_description,
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="""\
examples:
  # Validate a runfile already downloaded locally (extracts it first)
  %(prog)s ~/rocm-installer-10.4.0.run --gfx-list gfx900,gfx906,gfx908,gfx90a,gfx90c,gfx942,gfx950,gfx1010,gfx1011,gfx1012,gfx1030,gfx1031,gfx1032,gfx1033,gfx1034,gfx1035,gfx1036,gfx1100,gfx1101,gfx1102,gfx1103,gfx1150,gfx1151,gfx1152,gfx1153,gfx1170,gfx1171,gfx1200,gfx1201,gfx1250

  # Validate a runfile from a URL (downloads, then extracts)
  %(prog)s https://nightly.repo.amd.com/rocm/core/linux-installers/rocm-installer-10.4.0.run --gfx-list gfx942,gfx950

  # Validate a runfile you already extracted with 'bash <runfile> noexec' and validate the contents of the tarred test packages for each gfx arch.
  %(prog)s --content-path ~/rocm-installer --gfx-list gfx942,gfx1100 --test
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
        required=True,
        help="Comma-delimited list of gfx architectures the runfile is expected to contain "
        "(e.g. 'gfx942,gfx1100,gfx1201')",
    )
    parser.add_argument(
        "--test",
        action="store_true",
        help="Expect the runfile installer to contain test packages. Also validates the "
        "component-rocm/tests-<gfx>.tar.xz files.",
    )
    parser.add_argument(
        "--cleanup",
        action="store_true",
        help="Delete the files and directories this script creates (the downloaded runfile "
        "in the current directory and the extracted contents) when it finishes. By default they are kept. "
        "Only valid with a runfile path/URL, not with --content-path. "
        "Never deletes a local runfile you pass in.",
    )
    args = parser.parse_args(argv)
    if args.cleanup and args.content_path:
        parser.error("--cleanup cannot be used with --content-path")
    return args


def main(argv=None):
    args = parse_args(argv)
    try:
        return validate(args)
    finally:
        if args.cleanup:
            cleanup_created_paths()
        elif CREATED_PATHS:
            print("Kept (use --cleanup to remove): " + ", ".join(CREATED_PATHS))


def validate(args):
    if args.content_path:
        content_path = resolve_content_path(args.content_path)
    else:
        content_path = extract_runfile(resolve_runfile(args.runfile))

    print(f"\nContent path: {content_path}")

    amdgpu_distro_list = [
        "el8",
        "el9",
        "el10",
        "sle15",
        "sle16",
        "ub22",
        "ub24",
        "ub26",
    ]

    # runfile creates a base "gfx arch" for deps for non-gfx specific ROCm packages.
    args.gfx_list.add("base")
    gfx_list = sorted(args.gfx_list, key=version_key)
    print(f"\nExpected gfx list: {",".join(gfx_list)}")

    is_valid = validate_content_files(
        gfx_list=gfx_list, content_path=content_path, is_test_packages=args.test
    )

    if not validate_required_deps(
        gfx_list=gfx_list,
        distro_list=amdgpu_distro_list,
        content_path=content_path,
    ):
        is_valid = False

    if is_valid:
        print("\nPASSED")
    else:
        print("\nFAILED")

    return 0 if is_valid else 1


if __name__ == "__main__":
    sys.exit(main())
