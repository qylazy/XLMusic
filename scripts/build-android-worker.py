#!/usr/bin/env python3
"""Package the existing bounded QuickJS worker as a native Android executable."""
import os
from pathlib import Path
import platform
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
TARGETS = {
    "android-arm64": ("arm64-v8a", "aarch64-linux-android", "aarch64-linux-android"),
    "android-arm": ("armeabi-v7a", "armv7-linux-androideabi", "armv7a-linux-androideabi"),
    "android-x64": ("x86_64", "x86_64-linux-android", "x86_64-linux-android"),
}


def build(ndk, dest, targets):
    host = {"Darwin": "darwin", "Linux": "linux", "Windows": "windows"}[platform.system()]
    llvm = ndk / "toolchains" / "llvm" / "prebuilt" / f"{host}-x86_64"
    tools = llvm / "bin"
    env = dict(os.environ)
    env.setdefault("CARGO_BUILD_JOBS", "3")
    if host == "darwin" and "LIBCLANG_PATH" not in env:
        clang = subprocess.check_output(["xcrun", "--find", "clang"], text=True).strip()
        env["LIBCLANG_PATH"] = str(Path(clang).parent.parent / "lib")
    for name in targets:
        abi, triple, clang_triple = TARGETS[name]
        target = triple.replace("-", "_")
        cc = tools / (f"{clang_triple}24-clang" + (".cmd" if host == "windows" else ""))
        if not cc.is_file():
            raise SystemExit(f"Android NDK tool not found: {cc}")
        opts = {
            f"CC_{target}": str(cc),
            f"AR_{target}": str(tools / "llvm-ar"),
            f"CARGO_TARGET_{target.upper()}_LINKER": str(cc),
            f"CARGO_TARGET_{target.upper()}_RUSTFLAGS": "-C link-arg=-Wl,-z,max-page-size=16384",
            "BINDGEN_EXTRA_CLANG_ARGS": f'--target={clang_triple}24 --sysroot="{llvm / "sysroot"}"',
        }
        subprocess.run(
            ["cargo", "build", "--locked", "-p", "xl-source-worker", "--release", "--target", triple],
            cwd=ROOT, env={**env, **opts}, check=True,
        )
        binary = Path(env.get("CARGO_TARGET_DIR", ROOT / "target")) / triple / "release" / "xl-source-worker"
        output = dest / abi / "libxl_source_worker.so"
        output.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(binary, output)
        subprocess.run([tools / "llvm-strip", "--strip-unneeded", output], check=True)
        output.chmod(0o755)
    for name, (abi, _, _) in TARGETS.items():
        if name not in targets:
            (dest / abi / "libxl_source_worker.so").unlink(missing_ok=True)


if __name__ == "__main__":
    build(Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3].split(","))
