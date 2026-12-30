#!/usr/bin/env python3
"""Check the actual ARM64 release archive before copying it into dist."""
import re
import struct
import subprocess
import sys
import zipfile
from pathlib import Path


PACKAGE = "com.xinglanzhenke.xl_music"
PAGE_SIZE = 16 * 1024
REQUIRED = {"libapp.so", "libxl_core.so", "libxl_source_worker.so", "libmpv.so", "libflutter.so"}
NOTIFICATION_ICONS = {
    "ic_music", "ic_like", "ic_liked", "ic_unlock", "audio_service_skip_previous",
    "audio_service_skip_next", "audio_service_pause", "audio_service_play_arrow",
}
LAUNCHER_ASSETS = {
    "ic_launcher_background", "ic_launcher_foreground", "ic_launcher_monochrome",
    "ic_launcher_splash", "launch_background",
}
OFFICIAL_APPS = {
    "com.netease.cloudmusic", "com.tencent.mobileqq", "com.tencent.mm",
    "com.tencent.qqmusic", "com.kugou.android", "com.ss.android.ugc.aweme",
    "com.luna.music", "com.apple.android.music", "com.spotify.music",
}


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def check_mobile_access(info, manifest):
    # Check the merged release manifest. A dependency or build flavor can
    # change both package visibility and the permissions seen by the user.
    visible = set(re.findall(
        r'E: package[^\n]*\n\s+A: android:name(?:\([^)]+\))?="([^"]+)"', manifest,
    ))
    missing = OFFICIAL_APPS - visible
    require(not missing, f"Missing Android app visibility: {sorted(missing)}")
    permissions = set(re.findall(r"uses-permission[^:]*: name='android\.permission\.([^']+)'", info))
    extra = permissions & {
        "CAMERA", "RECORD_AUDIO", "READ_MEDIA_IMAGES", "READ_MEDIA_VIDEO",
        "READ_MEDIA_VISUAL_USER_SELECTED", "WRITE_EXTERNAL_STORAGE",
        "MANAGE_EXTERNAL_STORAGE", "QUERY_ALL_PACKAGES",
    }
    require(not extra, f"Unexpected Android permissions: {sorted(extra)}")
    require(
        "READ_EXTERNAL_STORAGE" not in permissions or re.search(
            r"READ_EXTERNAL_STORAGE'[^\n]*maxSdkVersion='(?:[12]\d|3[0-2])'", info,
        ),
        "Legacy audio access must end by Android 12L",
    )


def check_launch_resources(info, resources):
    minimum = re.search(r"^sdkVersion:'(\d+)'", info, re.MULTILINE)
    require(minimum and int(minimum[1]) <= 24, "The APK no longer installs on Android 7")
    require(re.search(r"\bmipmap/ic_launcher\b", resources), "Missing launcher icon")
    drawables = set(re.findall(r"\bdrawable/([\w]+)", resources))
    missing = LAUNCHER_ASSETS - drawables
    require(not missing, f"Missing Android launcher artwork: {sorted(missing)}")
    missing = NOTIFICATION_ICONS - drawables
    require(not missing, f"Missing Android media control icons: {sorted(missing)}")


def check_elf(stream, name):
    header = stream.read(64)
    require(
        len(header) == 64 and header[:6] == b"\x7fELF\x02\x01" and
        struct.unpack_from("<H", header, 18)[0] == 183,
        f"{name} is not a 64-bit AArch64 ELF",
    )
    offset = struct.unpack_from("<Q", header, 32)[0]
    stride, count = struct.unpack_from("<HH", header, 54)
    require(stride >= 56 and count > 0, f"Missing program headers in {name}")
    stream.seek(offset)
    loads = 0
    writable = []
    relro_ends = []
    for _ in range(count):
        entry = stream.read(stride)
        require(len(entry) == stride, f"Truncated program headers in {name}")
        kind, flags, start, address, _, _, size, alignment = struct.unpack_from("<IIQQQQQQ", entry)
        if kind == 1:  # PT_LOAD
            loads += 1
            require(
                alignment >= PAGE_SIZE and alignment & (alignment - 1) == 0 and
                (address - start) % PAGE_SIZE == 0,
                f"{name} does not support 16 KiB page alignment",
            )
            if flags & 2 and size:  # PF_W
                writable.append((address, address + size))
        elif kind == 0x6474E552 and size:  # PT_GNU_RELRO
            relro_ends.append(address + size)
    require(loads, f"Missing load segments in {name}")
    # A linker protects whole pages. A non-aligned RELRO end is fine if
    # the remaining bytes in that page do not contain writable data.
    for end in relro_ends:
        page_end = (end + PAGE_SIZE - 1) & -PAGE_SIZE
        require(
            end == page_end or not any(a < page_end and b > end for a, b in writable),
            f"{name} has writable data sharing the last 16 KiB RELRO page",
        )


def main():
    apk, aapt, version = sys.argv[1:]
    name, build = version.split("+")
    info = subprocess.check_output([aapt, "dump", "badging", apk], text=True)
    # Flutter's --split-per-abi reserves the 2000 offset for arm64-v8a.
    expected = f"package: name='{PACKAGE}' versionCode='{2000 + int(build)}' versionName='{name}'"
    require(expected in info, "Unexpected Android package or version")
    require(f"launchable-activity: name='{PACKAGE}.MainActivity'" in info, "Unexpected launcher")
    require("application-debuggable" not in info, "Refusing a debuggable package")
    manifest = subprocess.check_output([aapt, "dump", "xmltree", apk, "AndroidManifest.xml"], text=True)
    check_mobile_access(info, manifest)
    resources = subprocess.check_output([aapt, "dump", "resources", apk], text=True)
    check_launch_resources(info, resources)
    with zipfile.ZipFile(apk) as archive:
        libs = set()
        for item in archive.namelist():
            if item.startswith("lib/") and not item.endswith("/"):
                require(item.startswith("lib/arm64-v8a/"), f"Unexpected ABI in {item}")
                libs.add(Path(item).name)
                with archive.open(item) as stream:
                    check_elf(stream, item)
            if re.fullmatch(r"classes\d*\.dex", item):
                dex = archive.read(item)
                require(b"xl.probe.qr" not in dex and b"/ProbeActivity;" not in dex,
                        "Test activity leaked into a release package")
        require(REQUIRED <= libs, f"Missing native libraries: {sorted(REQUIRED - libs)}")
    print(f"Verified {PACKAGE} {version}, {len(libs)} ARM64 libraries, 16 KiB ELF alignment and RELRO")


if __name__ == "__main__":
    main()
