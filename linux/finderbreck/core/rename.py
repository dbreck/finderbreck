"""Batch rename: works out the new names and refuses any set that would lose a file."""
import re
from .paths import split_name


def new_names(names, find="", replace="", prefix="", suffix="", case="keep", number=False, start=1, base="", regex=False):
    out = []
    width = max(2, len(str(start + len(names) - 1)))
    for index, name in enumerate(names):
        stem, ext = split_name(name)
        if base:
            stem = base
        if find:
            stem = re.sub(find, replace, stem) if regex else re.sub(re.escape(find), lambda _: replace, stem, flags=re.I)
        if case == "lower":
            stem = stem.lower()
        elif case == "upper":
            stem = stem.upper()
        elif case == "title":
            stem = stem.title()
        elif case == "kebab":
            stem = re.sub(r"[^\w]+|_+", "-", stem.lower()).strip("-") or stem
        stem = prefix + stem + suffix
        if number:
            stem += ("-" if case == "kebab" else " ") + str(start + index).zfill(width)
        out.append(stem + ext)
    return out


def problems(old, new, existing):
    """{position: reason}. `existing` is every name in the folder."""
    out, moving, seen = {}, set(old), {}
    for index, name in enumerate(new):
        if not name.strip() or name in (".", ".."):
            out[index] = "Empty name"
        elif "/" in name or "\0" in name:
            out[index] = "Can’t contain /"
        elif len(name.encode()) > 255:
            out[index] = "Too long"
        elif name in seen:
            out[index] = "Same as another"
        elif name in existing and name not in moving:
            out[index] = "Already taken"
        seen[name] = index
    return out
