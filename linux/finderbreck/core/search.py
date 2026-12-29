"""Find Files: walks a folder without following links."""
import fnmatch
import os
import stat
import time

KINDS = {
    "folder": None,
    "image": {"png", "jpg", "jpeg", "gif", "webp", "avif", "svg", "tif", "tiff", "heic", "bmp", "ico", "raw", "cr2", "nef", "dng", "psd", "xcf"},
    "video": {"mp4", "mkv", "mov", "avi", "webm", "m4v", "mpg", "mpeg", "wmv", "flv", "ogv", "mts"},
    "audio": {"mp3", "flac", "wav", "ogg", "opus", "m4a", "aac", "wma", "aiff"},
    "document": {"pdf", "doc", "docx", "odt", "rtf", "txt", "md", "xls", "xlsx", "ods", "csv", "ppt", "pptx", "odp", "epub", "html"},
    "archive": {"zip", "gz", "tgz", "xz", "bz2", "zst", "tar", "7z", "rar", "iso", "rpm", "deb"},
}
SKIP = {"/proc", "/sys", "/dev", "/run"}


def matcher(text):
    text = text.strip().lower()
    if any(c in text for c in "*?["):
        return lambda name: fnmatch.fnmatchcase(name.lower(), text)
    words = text.split()
    return lambda name: all(word in name.lower() for word in words)


def contains(path, needle, size, limit=64 << 20):
    """Whether a text file holds `needle` (lowercase bytes). Binary and very large files are passed over."""
    if size > limit or size == 0:
        return False
    try:
        with open(path, "rb") as handle:
            tail, first = b"", True
            while chunk := handle.read(1 << 18):
                if first and b"\0" in chunk[:4096]:
                    return False
                first = False
                if needle in (tail + chunk).lower():
                    return True
                tail = chunk[-len(needle):]
    except OSError:
        pass
    return False


def search(root, name="", kind=None, text="", days=0, min_size=0, hidden=False, stop=lambda: False):
    """Yields (path, stat). `kind` is a key of KINDS."""
    wanted, needle = matcher(name), text.lower().encode()
    since = time.time() - days * 86400 if days else 0
    stack = [root]
    while stack:
        if stop():
            return
        try:
            entries = sorted(os.scandir(stack.pop()), key=lambda e: e.name.lower())
        except OSError:
            continue
        folders = []
        for entry in entries:
            if stop():
                return
            if entry.name.startswith(".") and not hidden:
                continue
            try:
                is_dir = entry.is_dir(follow_symlinks=False)
                if is_dir and entry.path not in SKIP:
                    folders.append(entry.path)
                if name and not wanted(entry.name):
                    continue
                if kind == "folder":
                    if not is_dir:
                        continue
                elif kind and (is_dir or entry.name.rpartition(".")[2].lower() not in KINDS[kind]):
                    continue
                info = entry.stat(follow_symlinks=False)
                if since and info.st_mtime < since or min_size and (is_dir or info.st_size < min_size):
                    continue
                if needle and not (stat.S_ISREG(info.st_mode) and contains(entry.path, needle, info.st_size)):
                    continue
                yield entry.path, info
            except OSError:
                continue
        stack += reversed(folders)
