"""Helpers for looking up package versions from AMD-hosted repos and docs."""

import re
import sys
from urllib.error import HTTPError, URLError
from urllib.request import urlopen

AMDGPU_DOCS_URL = "https://instinct.docs.amd.com/projects/amdgpu-docs/en/latest/"
GRAPHICS_LATEST_URL = "https://repo.radeon.com/graphics/latest/el/10/main/x86_64/"


def fetch_index(url: str, retries: int = 3) -> str:
    """Fetch HTML content from URL.

    Args:
        url: The URL to fetch
        retries: Number of retry attempts on failure
    """
    print(f"Fetching {url}")
    for attempt in range(retries):
        try:
            with urlopen(url, timeout=30) as response:
                return response.read().decode("utf-8")
        except (HTTPError, URLError) as e:
            print(f"Error fetching {url} (attempt {attempt + 1}/{retries}): {e}")
            if attempt + 1 >= retries:
                raise


def get_amdgpu_driver_version() -> str:
    """Fetch the latest released AMDGPU driver version from AMD instinct docs.

    Returns:
        Value in the format expected by pullamdgpu= (e.g. "release,31.50")
    """
    html = fetch_index(url=AMDGPU_DOCS_URL)

    match = re.search(r"AMD GPU Driver \(amdgpu\).*?(\d+\.\d+(?:\.\d+)?)", html)
    if not match:
        print(
            f"ERROR: Unable to auto-detect the latest release version of the amdgpu driver here: {AMDGPU_DOCS_URL}"
        )
        sys.exit(1)

    version = match.group(1)
    print(f"Latest released AMDGPU driver: {version}")

    # https://repo.radeon.com/amdgpu/ doesn't list patch versions ending in .0
    # (e.g. 31.50.0 is listed as 31.50), so drop the .0 patch version.
    parts = version.split(".")
    if len(parts) == 3 and parts[2] == "0":
        version = f"{parts[0]}.{parts[1]}"
        print(f"Dropped .0 patch version: {version}")

    return f"release,{version}"


def get_graphics_latest_version() -> str:
    """Fetch the latest graphics version from the 'latest' graphics repo.

    Parses the amdgpu package name, e.g.
    amdgpu-26.17.26170000-2428522.el10.x86_64.rpm -> 26.17

    Returns:
        Value in the format expected by pullgraphics= (e.g. "release,26.17")
    """
    try:
        html = fetch_index(url=GRAPHICS_LATEST_URL)
    except (HTTPError, URLError) as e:
        print(f"ERROR: Failed to fetch {GRAPHICS_LATEST_URL}: {e}")
        sys.exit(1)

    matches = re.findall(
        pattern=r"amdgpu-(\d+)\.(\d+)\.\d+-\d+\.el10\.x86_64\.rpm", string=html
    )
    if not matches:
        print(f"ERROR: Could not find amdgpu package in {GRAPHICS_LATEST_URL}")
        sys.exit(1)

    major, minor = max(matches, key=lambda m: (int(m[0]), int(m[1])))
    version = f"{major}.{minor}"
    print(f"Latest graphics version: {version}")
    return f"release,{version}"
