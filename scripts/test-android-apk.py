"""Host-only checks for APK validation, using synthetic AArch64 headers."""
import io
from pathlib import Path
import runpy
import struct
import unittest


checks = runpy.run_path(str(Path(__file__).with_name("check-android-apk.py")))
check_elf = checks["check_elf"]
check_mobile_access = checks["check_mobile_access"]
check_launch_resources = checks["check_launch_resources"]


def elf(*segments):
    header = bytearray(64)
    header[:6] = b"\x7fELF\x02\x01"
    struct.pack_into("<H", header, 18, 183)
    struct.pack_into("<Q", header, 32, 64)
    struct.pack_into("<HH", header, 54, 56, len(segments))
    return io.BytesIO(header + b"".join(segments))


def segment(start, end, *, relro=False, align=16384, flags=6, offset=0):
    return struct.pack(
        "<IIQQQQQQ", 0x6474E552 if relro else 1, flags, (start % 16384) + offset,
        start, 0, end - start, end - start, align,
    )


class AndroidPackageTest(unittest.TestCase):
    manifest = "\n".join(
        f'  E: package (line=32)\n    A: android:name(0x01010003)="{package}"'
        for package in checks["OFFICIAL_APPS"]
    )

    def test_release_must_keep_launch_and_media_resources(self):
        resources = "mipmap/ic_launcher\n" + "\n".join(
            f"drawable/{name}" for name in checks["LAUNCHER_ASSETS"] | checks["NOTIFICATION_ICONS"]
        )
        check_launch_resources("sdkVersion:'24'", resources)
        for value in ("mipmap/ic_launcher", "ic_launcher_monochrome", "launch_background", "ic_liked"):
            with self.subTest(value=value), self.assertRaises(SystemExit):
                check_launch_resources("sdkVersion:'24'", resources.replace(value, ""))
        with self.assertRaisesRegex(SystemExit, "Android 7"):
            check_launch_resources("sdkVersion:'26'", resources)

    def test_scanners_must_be_visible_in_merged_manifest(self):
        check_mobile_access("", self.manifest)
        with self.assertRaisesRegex(SystemExit, "com.tencent.mm"):
            check_mobile_access("", self.manifest.replace("com.tencent.mm", "example.unrelated"))

    def test_qr_gallery_flow_needs_no_photo_or_camera_access(self):
        legacy = "uses-permission: name='android.permission.READ_EXTERNAL_STORAGE'"
        check_mobile_access(legacy + " maxSdkVersion='32'", self.manifest)
        with self.assertRaisesRegex(SystemExit, "12L"):
            check_mobile_access(legacy, self.manifest)
        for name in ("CAMERA", "READ_MEDIA_IMAGES", "QUERY_ALL_PACKAGES", "WRITE_EXTERNAL_STORAGE"):
            with self.subTest(name=name), self.assertRaisesRegex(SystemExit, name):
                check_mobile_access(f"uses-permission: name='android.permission.{name}'", self.manifest)

    def test_aligned_relro_allows_writable_tail(self):
        check_elf(elf(segment(0x4000, 0x9000), segment(0x4000, 0x8000, relro=True)), "one.so")

    def test_padding_between_relro_and_next_load_is_safe(self):
        check_elf(elf(
            segment(0x4680, 0x5000), segment(0x4680, 0x5000, relro=True),
            segment(0x8000, 0x9000),
        ), "two.so")

    def test_non_aligned_relro_must_not_cover_writable_data(self):
        for start in (0x4000, 0x5800):
            with self.subTest(start=start), self.assertRaisesRegex(SystemExit, "RELRO"):
                check_elf(elf(
                    segment(0x4000, 0x5000, relro=True), segment(start, 0x6000),
                ), "overlap.so")

    def test_rejects_4k_bad_offsets_and_short_tables(self):
        for fields in ({"align": 4096}, {"align": 24576}, {"offset": 4096}):
            with self.subTest(fields=fields), self.assertRaisesRegex(SystemExit, "alignment"):
                check_elf(elf(segment(0x4000, 0x8000, **fields)), "bad.so")
        clipped = elf(segment(0x4000, 0x8000)).getvalue()[:-1]
        with self.assertRaisesRegex(SystemExit, "Truncated"):
            check_elf(io.BytesIO(clipped), "short.so")


if __name__ == "__main__":
    unittest.main()
