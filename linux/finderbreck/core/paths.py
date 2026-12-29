"""The Copy Path formats, matching the Mac app."""
import os
from urllib.parse import quote

FORMATS = [("posix", "Path"), ("terminal", "Terminal"), ("shell", "Shell Quoted"), ("tilde", "Tilde (~/) Path"), ("uri", "file:// URL"),
           ("relative", "Relative to Project"), ("name", "Filename"), ("stem", "Name Without Extension"), ("markdown", "Markdown Link"),
           ("html", "HTML Snippet"), ("css", "CSS url()")]
IMAGES = {"png", "jpg", "jpeg", "gif", "webp", "avif", "svg", "tiff", "tif", "heic", "ico"}
MARKERS = (".git", "package.json", "Package.swift", "wp-config.php", "composer.json", "pyproject.toml", "Cargo.toml", "Makefile")


def terminal_escape(path):
    return "".join("\\" + c if c in " \t\n\\\"'`$&|;<>()*?[]{}~!#" else c for c in path)


def shell_quote(path):
    if path and all(c.isascii() and (c.isalnum() or c in "/_-.,:@+") for c in path):
        return path
    return "'" + path.replace("'", "'\\''") + "'"


def split_name(name):
    """('report.tar', '.gz') style split that keeps .tar.gz together and leaves dotfiles alone."""
    for double in (".tar.gz", ".tar.xz", ".tar.bz2", ".tar.zst"):
        if name.lower().endswith(double) and len(name) > len(double):
            return name[:-len(double)], name[-len(double):]
    return os.path.splitext(name)


def project_root(path):
    folder = path if os.path.isdir(path) else os.path.dirname(path)
    for _ in range(24):
        if folder in ("/", "", os.path.expanduser("~")):
            return None
        if any(os.path.exists(os.path.join(folder, marker)) for marker in MARKERS):
            return folder
        folder = os.path.dirname(folder)
    return None


def format_path(path, style, uri=None, base=None, home=None):
    """`uri` is given for files on servers, whose address is more use than the hidden local path."""
    home = home or os.path.expanduser("~")
    name = os.path.basename(path.rstrip("/")) or path
    stem, ext = split_name(name)
    ext = ext.lstrip(".").lower()
    if style == "name":
        return name
    if style == "stem":
        return stem
    full = uri or path
    if style == "posix":
        return full
    if style == "terminal":
        return terminal_escape(full)
    if style == "shell":
        return shell_quote(full)
    if style == "uri":
        return uri or "file://" + quote(path)
    if style == "tilde":
        if uri:
            return uri
        return "~" + path[len(home):] if path == home or path.startswith(home + "/") else path
    anchor = None if uri else project_root(path) or base
    rel = os.path.relpath(path, anchor) if anchor else full
    if style == "relative":
        return rel
    if style == "markdown":
        return f"![{stem}]({quote(rel, safe='/:@')})" if ext in IMAGES else f"[{name}]({uri or 'file://' + quote(path)})"
    if style == "html":
        if ext in IMAGES:
            return f'<img src="{rel}" alt="{stem}" />'
        if ext == "css":
            return f'<link rel="stylesheet" href="{rel}" />'
        if ext in ("js", "mjs"):
            return f'<script src="{rel}"></script>'
        return f'<a href="{rel}">{name}</a>'
    if style == "css":
        return "url('%s')" % (rel if rel.startswith(("/", "./", "../")) or "://" in rel else "./" + rel)
    raise ValueError(style)
