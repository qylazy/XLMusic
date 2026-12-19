#!/bin/bash
set -euo pipefail

if [[ $# != 2 && $# != 3 ]]; then
  printf 'Usage: %s <absolute XLMusic.app path> <absolute install directory> [absolute backup directory]\n' "$0" >&2
  exit 2
fi

script_dir=$(cd -- "$(dirname -- "$0")" && pwd -P)
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
export TMPDIR=/private/tmp
exec /usr/bin/python3 -I - "$script_dir/verify-macos.sh" "$@" <<'PYTHON'
import ctypes
import errno
import fcntl
import hashlib
import os
import plistlib
import re
import shutil
import signal
import stat
import subprocess
import sys
import uuid
from contextlib import ExitStack, contextmanager
from pathlib import Path

APP = "XLMusic.app"
EXECUTABLE = "XLMusic"
BUNDLE_ID = "com.xinglanzhenke.xlMusic"
DIRECTORY = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
READ_FILE = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK
RENAME_SWAP = 0x00000002
RENAME_EXCL = 0x00000004
stopping = None


class InstallError(Exception):
    pass


def identity(info):
    return info.st_dev, info.st_ino


def absolute(argument):
    if not argument.startswith("/") or ".." in argument.split("/"):
        raise InstallError(f"Expected an absolute path without '..': {argument}")
    return Path("/" + argument.lstrip("/"))


def open_directory(path):
    fd = os.open("/", DIRECTORY)
    chain = [identity(os.fstat(fd))]
    try:
        for component in path.parts[1:]:
            child = os.open(component, DIRECTORY, dir_fd=fd)
            os.close(fd)
            fd = child
            chain.append(identity(os.fstat(fd)))
        return fd, tuple(chain)
    except BaseException:
        os.close(fd)
        raise


class Directory:
    def __init__(self, stack, path, parent=None):
        self.path = path
        if parent is None:
            self.fd, self.chain = open_directory(path)
        else:
            self.fd = os.open(path.name, DIRECTORY, dir_fd=parent.fd)
            self.chain = parent.chain + (identity(os.fstat(self.fd)),)
        stack.callback(os.close, self.fd)
        self.key = self.chain[-1]

    def check(self):
        fd, chain = open_directory(self.path)
        os.close(fd)
        if chain != self.chain:
            raise InstallError(f"Directory was replaced: {self.path}")

    def entry(self, name):
        try:
            return identity(os.stat(name, dir_fd=self.fd, follow_symlinks=False))
        except FileNotFoundError:
            return None


@contextmanager
def in_directory(directory):
    saved = os.open(".", DIRECTORY)
    try:
        os.fchdir(directory.fd)
        yield
    finally:
        os.fchdir(saved)
        os.close(saved)


@contextmanager
def workspace(parent):
    parent.check()
    name = f".xlmusic-install.{uuid.uuid4().hex}"
    os.mkdir(name, mode=0o700, dir_fd=parent.fd)
    with ExitStack() as handles:
        work = Directory(handles, parent.path / name, parent)
        work.keep = False
        try:
            yield work
        finally:
            if not work.keep:
                # Remove files from the pinned workspace even if an ancestor moved.
                with in_directory(work):
                    for entry in os.listdir(work.fd):
                        if stat.S_ISDIR(os.lstat(entry).st_mode):
                            shutil.rmtree(entry)
                        else:
                            os.unlink(entry)
                if parent.entry(name) == work.key:
                    os.rmdir(name, dir_fd=parent.fd)
                else:
                    raise InstallError(f"Workspace was moved: {work.path}")


def record_signal(signum, frame):
    global stopping
    stopping = signum


def check_interrupted():
    if stopping is not None:
        raise InstallError(f"Interrupted by signal {stopping}")


def run(*arguments, directories=(), cwd=None, stdout=None):
    check_interrupted()
    for directory in directories:
        directory.check()
    if cwd:
        with in_directory(cwd):
            subprocess.run(arguments, check=True, stdout=stdout)
    else:
        subprocess.run(arguments, check=True, stdout=stdout)
    for directory in directories:
        directory.check()
    check_interrupted()


def bundle_info(bundle):
    with ExitStack() as contents:
        directory = Directory(contents, bundle.path / "Contents", bundle)
        with os.fdopen(os.open("Info.plist", READ_FILE, dir_fd=directory.fd), "rb") as info:
            if not stat.S_ISREG(os.fstat(info.fileno()).st_mode):
                raise InstallError(f"Expected a regular Info.plist in {bundle.path}")
            metadata = plistlib.load(info)
        if not isinstance(metadata, dict) or (
                metadata.get("CFBundleIdentifier"), metadata.get("CFBundleExecutable"),
                metadata.get("CFBundlePackageType")) != (BUNDLE_ID, EXECUTABLE, "APPL"):
            raise InstallError(f"Unexpected bundle identifier, executable or package type: {bundle.path}")
        binaries = Directory(contents, directory.path / "MacOS", directory)
        binary = os.stat(EXECUTABLE, dir_fd=binaries.fd, follow_symlinks=False)
        if not stat.S_ISREG(binary.st_mode) or not binary.st_mode & 0o111:
            raise InstallError(f"Expected a regular executable in {binaries.path}")
        return metadata, identity(binary)


def verify_old(bundle):
    metadata, executable = bundle_info(bundle)
    run("/usr/bin/codesign", "--verify", "--deep", "--strict", "--all-architectures",
        f'-R=identifier "{BUNDLE_ID}"', bundle.path, directories=(bundle,))
    return metadata, executable


def raise_walk_error(error):
    raise error


def payload(bundle):
    bundle.check()
    entries = {".": (os.fstat(bundle.fd).st_mode, None)}
    for path, directories, files, fd in os.fwalk(".", onerror=raise_walk_error, dir_fd=bundle.fd):
        for name in directories + files:
            info = os.stat(name, dir_fd=fd, follow_symlinks=False)
            if stat.S_ISLNK(info.st_mode):
                value = os.readlink(name, dir_fd=fd)
            elif stat.S_ISDIR(info.st_mode):
                value = None
            elif stat.S_ISREG(info.st_mode):
                digest = hashlib.sha256()
                with os.fdopen(os.open(name, READ_FILE, dir_fd=fd), "rb") as file:
                    if identity(os.fstat(file.fileno())) != identity(info):
                        raise InstallError(f"File was replaced in {bundle.path}: {path}/{name}")
                    for block in iter(lambda: file.read(1024 * 1024), b""):
                        digest.update(block)
                value = digest.digest()
            else:
                raise InstallError(f"Unexpected file type in {bundle.path}: {path}/{name}")
            entries[os.path.join(path, name)] = (info.st_mode, value)
    bundle.check()
    return entries


def require_payload(bundle, expected):
    if payload(bundle) != expected:
        raise InstallError(f"Bundle contents differ: {bundle.path}")


def require_stopped(target, executable):
    libproc = ctypes.CDLL("/usr/lib/libproc.dylib", use_errno=True)
    libproc.proc_listallpids.argtypes = [ctypes.c_void_p, ctypes.c_int]
    libproc.proc_pidpath.argtypes = [ctypes.c_int, ctypes.c_void_p, ctypes.c_uint32]
    capacity = libproc.proc_listallpids(None, 0)
    if capacity <= 0:
        raise InstallError("Could not enumerate running processes")
    while True:
        pids = (ctypes.c_int * (capacity + 64))()
        count = libproc.proc_listallpids(pids, ctypes.sizeof(pids))
        if count <= 0:
            raise InstallError("Could not enumerate running processes")
        if count < len(pids):
            break
        capacity = len(pids) * 2

    target_binary = target / "Contents" / "MacOS" / EXECUTABLE
    buffer = ctypes.create_string_buffer(4096)  # PROC_PIDPATHINFO_MAXSIZE
    for pid in pids[:count]:
        if pid <= 0:
            continue
        if libproc.proc_pidpath(pid, buffer, len(buffer)) <= 0:
            error = ctypes.get_errno()
            if error in (errno.ESRCH, errno.ENOENT):
                continue
            raise InstallError(f"Could not inspect executable for PID {pid}: {os.strerror(error)}")
        path = Path(os.fsdecode(buffer.value))
        if path.name.casefold() != EXECUTABLE.casefold():
            continue
        running = path == target_binary
        if not running:
            try:
                running = identity(path.stat()) == executable
            except OSError:
                continue
        if running:
            raise InstallError(f"Target app is running (PID {pid}): {target}")


def rename(source, source_name, destination, destination_name, flags):
    # renameatx_np uses the same atomic flags as renamex_np with pinned parents.
    native = ctypes.CDLL(None, use_errno=True).renameatx_np
    native.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p,
                       ctypes.c_uint]
    if native(source.fd, os.fsencode(source_name), destination.fd,
              os.fsencode(destination_name), flags) != 0:
        error = ctypes.get_errno()
        raise OSError(error, os.strerror(error), str(source.path / source_name),
                      None, str(destination.path / destination_name))


def backup_old(old, metadata, expected, backup):
    version, build = (metadata.get(key) for key in ("CFBundleShortVersionString", "CFBundleVersion"))
    for value in (version, build):
        if not isinstance(value, str) or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]{0,63}", value):
            raise InstallError(f"Invalid backup version or build in {old.path}")
    name = f"XLMusic-{version}-{build}.zip"
    if backup.entry(name) is not None:
        raise InstallError(f"Backup already exists: {backup.path / name}")

    with workspace(backup) as work:
        run("/usr/bin/ditto", "-c", "-k", "--keepParent", old.path, name,
            directories=(old, work), cwd=work)
        os.mkdir("extracted", mode=0o700, dir_fd=work.fd)
        run("/usr/bin/ditto", "-x", "-k", name, "extracted", directories=(work,), cwd=work)
        with ExitStack() as handles:
            extracted = Directory(handles, work.path / "extracted", work)
            restored = Directory(handles, extracted.path / APP, extracted)
            verify_old(restored)
            require_payload(restored, expected)
        backup.check()
        rename(work, name, backup, name, RENAME_EXCL)
    return backup.path / name


def replace(verifier, install, work, staged, expected, old, old_payload, old_executable, archive):
    old_key = old.key if old else None
    target = install.path / APP
    if old:
        require_stopped(target, old_executable)
    install.check()
    staged.check()
    if install.entry(APP) != old_key:
        raise InstallError(f"Target changed before installation: {target}")

    check_interrupted()
    work.keep = True
    try:
        rename(work, APP, install, APP, RENAME_SWAP if old else RENAME_EXCL)
    except OSError:
        work.keep = False
        raise

    displaced = old_key
    try:
        displaced = work.entry(APP)
        if install.entry(APP) != staged.key or displaced != old_key:
            raise InstallError(f"Bundle changed during the exchange: {target}")
        with ExitStack() as handles:
            installed = Directory(handles, target, install)
            run(verifier, installed.path, directories=(installed,), stdout=subprocess.DEVNULL)
            require_payload(installed, expected)
            if old:
                removed = Directory(handles, work.path / APP, work)
                require_payload(removed, old_payload)
                require_stopped(removed.path, old_executable)
            installed.check()
            # The staged copy preserves its source timestamps. Mark the bundle
            # as changed so macOS can notice a same-version replacement.
            os.utime(installed.fd, None)
            check_interrupted()
    except BaseException as failure:
        try:
            if install.entry(APP) != staged.key or work.entry(APP) != displaced:
                raise InstallError("The exchange entries changed")
            if old:
                rename(work, APP, install, APP, RENAME_SWAP)
            else:
                rename(install, APP, work, APP, RENAME_EXCL)
            if install.entry(APP) != displaced or work.entry(APP) != staged.key:
                raise InstallError("Could not confirm the rollback entries")
        except BaseException as rollback_error:
            recovery = f"; verified backup: {archive}" if archive else ""
            raise InstallError(
                f"{failure}; rollback failed: {rollback_error}; workspace retained: {work.path}{recovery}"
            ) from rollback_error
        work.keep = False
        outcome = f"restored prior entry at {target}" if old else f"removed unverified install at {target}"
        raise InstallError(f"{failure}; {outcome}") from failure
    work.keep = False


def install_app(verifier, source_arg, install_arg, backup_arg=None):
    source_path, install_path = map(absolute, (source_arg, install_arg))
    if source_path.name != APP:
        raise InstallError(f"Expected {APP}: {source_path}")

    with ExitStack() as stack:
        source = Directory(stack, source_path)
        bundle_info(source)
        run(verifier, source.path, directories=(source,), stdout=subprocess.DEVNULL)
        install = Directory(stack, install_path)
        backup = Directory(stack, absolute(backup_arg)) if backup_arg is not None else None
        if source.key in install.chain or (backup is not None and source.key in backup.chain):
            raise InstallError("Install and backup directories must be outside the input app")
        try:
            fcntl.flock(install.fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as error:
            raise InstallError(f"Another installation is using {install.path}") from error

        old = old_payload = old_executable = archive = None
        if install.entry(APP) is not None:
            old = Directory(stack, install.path / APP, install)
            if old.key in source.chain:
                raise InstallError("Input app and target must be separate bundles")
            if backup is not None and old.key in backup.chain:
                raise InstallError("Backup directory must be outside the target app")
            metadata, old_executable = verify_old(old)
            require_stopped(old.path, old_executable)
            old_payload = payload(old)

        expected = payload(source)
        with workspace(install) as work:
            run("/usr/bin/ditto", source.path, APP, directories=(source, work), cwd=work)
            staged = Directory(stack, work.path / APP, work)
            run(verifier, staged.path, directories=(staged,), stdout=subprocess.DEVNULL)
            require_payload(staged, expected)
            if old is not None and backup is not None:
                archive = backup_old(old, metadata, old_payload, backup)
            replace(verifier, install, work, staged, expected, old, old_payload, old_executable, archive)
        print(f"Installed: {install.path / APP}")
        if archive:
            print(f"Verified backup: {archive}")


for sig in (signal.SIGHUP, signal.SIGINT, signal.SIGTERM):
    signal.signal(sig, record_signal)
try:
    install_app(*sys.argv[1:])
except (InstallError, OSError, ValueError, subprocess.CalledProcessError) as error:
    print(f"install-macos: {error}", file=sys.stderr)
    sys.exit(1)
PYTHON
