"""Compress and extract, with the archive built under a hidden name first."""
import os
import shutil
import stat
import tarfile
import uuid
import zipfile
from .paths import split_name

KINDS = (".zip", ".tar.gz", ".tgz", ".tar.xz", ".txz", ".tar.bz2", ".tbz2", ".tar", ".tar.zst")


def can_extract(name):
    return name.lower().endswith(KINDS[:-1])


def free_path(folder, name):
    stem, ext = split_name(name)
    path, n = os.path.join(folder, name), 2
    while os.path.lexists(path):
        path, n = os.path.join(folder, f"{stem} {n}{ext}"), n + 1
    return path


def walk(path):
    yield path
    if os.path.isdir(path) and not os.path.islink(path):
        for entry in sorted(os.listdir(path)):
            yield from walk(os.path.join(path, entry))


def compress(paths, folder, name, check=lambda: None, progress=lambda name: None):
    """Makes `name` (.zip or .tar.gz) in `folder` and returns its path."""
    final, part = free_path(folder, name), os.path.join(folder, f".finderbreck-{uuid.uuid4().hex[:12]}.part")
    try:
        if name.endswith(".zip"):
            with zipfile.ZipFile(part, "w", zipfile.ZIP_DEFLATED, strict_timestamps=False) as archive:
                for top in paths:
                    for path in walk(top):
                        check()
                        inside = os.path.relpath(path, os.path.dirname(top))
                        progress(inside)
                        if os.path.islink(path):
                            info = zipfile.ZipInfo(inside)
                            info.create_system, info.external_attr = 3, (stat.S_IFLNK | 0o777) << 16
                            archive.writestr(info, os.readlink(path))
                        elif os.path.isdir(path) or os.path.isfile(path):
                            archive.write(path, inside)
        else:
            with tarfile.open(part, "w:gz") as archive:
                for top in paths:
                    for path in walk(top):
                        check()
                        inside = os.path.relpath(path, os.path.dirname(top))
                        progress(inside)
                        archive.add(path, inside, recursive=False)
        os.rename(part, final)
        return final
    except BaseException:
        if os.path.lexists(part):
            os.unlink(part)
        raise


def extract(path, folder, check=lambda: None, progress=lambda name: None):
    """Extracts into a new folder beside the archive. An archive holding one item gives just that item. Returns the new path."""
    part = os.path.join(folder, f".finderbreck-{uuid.uuid4().hex[:12]}.part")
    os.mkdir(part)
    try:
        if zipfile.is_zipfile(path):
            with zipfile.ZipFile(path) as archive:
                for info in archive.infolist():
                    check()
                    progress(info.filename)
                    parts = info.filename.replace("\\", "/").split("/")
                    if info.filename.startswith(("/", "\\")) or ".." in parts:
                        raise ValueError(f"This archive tries to write outside its folder (“{info.filename}”), so it wasn’t extracted.")
                    mode = info.external_attr >> 16
                    if stat.S_ISLNK(mode):
                        continue  # Links could point anywhere.
                    if info.flag_bits & 1:
                        raise ValueError("This archive needs a password, which FinderBreck can’t open yet.")
                    out = archive.extract(info, part)
                    if mode & 0o777 and not info.is_dir():
                        os.chmod(out, mode & 0o755 | 0o600)
        else:
            with tarfile.open(path) as archive:
                for member in archive:
                    check()
                    progress(member.name)
                    try:
                        archive.extract(member, part, filter="data")
                    except tarfile.FilterError as error:
                        raise ValueError(f"This archive tries to write outside its folder (“{member.name}”), so it wasn’t extracted.") from error
        inside = os.listdir(part)
        if len(inside) == 1:
            final = free_path(folder, inside[0])
            os.rename(os.path.join(part, inside[0]), final)
            os.rmdir(part)
        else:
            final = free_path(folder, split_name(os.path.basename(path))[0])
            os.rename(part, final)
        return final
    except BaseException:
        shutil.rmtree(part, ignore_errors=True)
        raise
