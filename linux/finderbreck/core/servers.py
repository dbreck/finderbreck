"""Turns what someone types into a server address."""
import re
from urllib.parse import quote, unquote, urlsplit

SCHEMES = {"smb": "smb", "cifs": "smb", "sftp": "sftp", "ssh": "sftp", "nfs": "nfs", "ftp": "ftp", "ftps": "ftps", "dav": "dav", "davs": "davs", "afp": "afp"}


def parse(text):
    """smb://server/share for any of: smb://server/share, \\\\server\\share, //server/share, server, server/share.
    A typed password is dropped: the desktop asks for it and keeps it in the keyring. Raises ValueError with words to show."""
    text = text.strip()
    if not text:
        raise ValueError("Type a server’s name or address.")
    if text.startswith("\\\\") or ("\\" in text and "://" not in text):
        text = text.replace("\\", "/")
    if text.startswith("//"):
        text = "smb:" + text
    scheme, found, rest = text.partition("://")
    if not found:
        if text.startswith(("/", "~", ".")):
            raise ValueError("That’s a folder on this computer, not a server.")
        scheme, rest = "smb", text
    known = SCHEMES.get(scheme.lower())
    if not known:
        raise ValueError(f"“{scheme}” isn’t a kind of server FinderBreck can connect to. Try smb, sftp, nfs, ftp or dav.")
    host, _, path = rest.partition("/")
    user, at, host = host.rpartition("@")
    user = user.partition(":")[0]
    if not re.fullmatch(r"(\[[0-9A-Fa-f:.%]+\]|[^\s:/\[\]@?#]+)(:\d{1,5})?", host):
        raise ValueError("That doesn’t look like a server’s name.")
    path = "/".join(quote(unquote(part), safe="!$&'()*+,;=:@") for part in path.split("/") if part)
    return f"{known}://{quote(unquote(user), safe=';') + '@' if at and user else ''}{host}/{path}"


def is_address(text):
    return text.strip().partition("://")[0].lower() in SCHEMES and "://" in text or text.startswith("\\\\")


def display(uri):
    """“Photos on danlinux”, or just “danlinux”."""
    parts = urlsplit(uri)
    host, share = (parts.hostname or parts.netloc), [unquote(p) for p in parts.path.split("/") if p]
    return f"{share[-1]} on {host}" if share else host
