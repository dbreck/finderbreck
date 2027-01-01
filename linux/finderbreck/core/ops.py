"""Copy, move, trash, delete, rename and undo.

Everything goes through GIO, so files on servers behave like local ones. Rules this file keeps:
- A new file or folder is built under a hidden name and renamed into place once complete, so stopping leaves nothing half done.
- Nothing is overwritten. A replaced item goes to the Trash, or on servers without one is set aside until the new one is in place.
- Moving to another disk copies, compares every size, and only then removes the original.
"""
import os
import threading
import time
import uuid
from urllib.parse import unquote
from gi.repository import Gio, GLib
from . import video
from .paths import split_name

NOFOLLOW = Gio.FileQueryInfoFlags.NOFOLLOW_SYMLINKS
E = Gio.IOErrorEnum
BASIC = "standard::name,standard::display-name,standard::type,standard::size"


class Stopped(Exception):
    pass


def failed_with(error, *codes):
    return isinstance(error, GLib.Error) and any(error.matches(Gio.io_error_quark(), code) for code in codes)


def explain(error):
    return error.message if isinstance(error, GLib.Error) else str(error)


def label(file):
    try:
        return file.query_info("standard::display-name", NOFOLLOW, None).get_display_name()
    except GLib.Error:
        return file.get_basename() or file.get_uri()


def exists(file):
    return file.query_exists(None)


def kind_of(file):
    return file.query_file_type(NOFOLLOW, None)


def children(folder, cancellable=None):
    listing = folder.enumerate_children(BASIC, NOFOLLOW, cancellable)
    try:
        while (info := listing.next_file(cancellable)) is not None:
            yield folder.get_child(info.get_name()), info
    finally:
        listing.close(None)


def free_name(folder, name, word="copy"):
    """`name` if it is free, otherwise “name (copy)”, “name (copy 2)” and so on."""
    if not exists(folder.get_child(name)):
        return name
    stem, ext = split_name(name)
    for n in range(1, 10000):
        tag = word if n == 1 else f"{word} {n}"
        candidate = f"{stem} ({tag}){ext}" if word else f"{stem} {n + 1}{ext}"
        if not exists(folder.get_child(candidate)):
            return candidate
    raise RuntimeError("Couldn’t find a free name.")


def hidden_name(folder):
    return folder.get_child(f".finderbreck-{uuid.uuid4().hex[:12]}.part")


def remove(file, cancellable=None):
    """Deletes a file or a whole folder, never following links."""
    try:
        file.delete(cancellable)
    except GLib.Error as error:
        if not failed_with(error, E.NOT_EMPTY) and not (failed_with(error, E.FAILED, E.IS_DIRECTORY, E.EXISTS) and kind_of(file) == Gio.FileType.DIRECTORY):
            raise
        for child, _ in list(children(file, cancellable)):
            remove(child, cancellable)
        file.delete(cancellable)


def rename_to(source, target):
    source.move(target, Gio.FileCopyFlags.NOFOLLOW_SYMLINKS | Gio.FileCopyFlags.NO_FALLBACK_FOR_MOVE, None, None)


class Job:
    """One piece of work on its own thread. `ask(source, existing, both_folders)` returns (choice, use_for_all), where choice is
    skip, replace, both or merge. `done(job)` is called on the worker thread."""

    def __init__(self, kind, title, sources, dest=None, ask=None, done=None):
        self.kind, self.title, self.sources, self.dest, self.ask, self.done = kind, title, list(sources), dest, ask, done
        self.cancellable = Gio.Cancellable()
        self.total = self.finished = self.files = self.files_done = self.kept = 0
        self.current, self.errors, self.undo, self.made, self.no_trash = "", [], [], [], []
        self.running, self.stopped, self.choice, self._part = True, False, {}, 0
        self.started = time.monotonic()

    def start(self):
        self.thread = threading.Thread(target=self.run, daemon=True)
        self.thread.start()
        return self

    def cancel(self):
        self.stopped = True
        self.cancellable.cancel()

    def check(self):
        if self.cancellable.is_cancelled():
            raise Stopped

    def run(self):
        try:
            getattr(self, "do_" + self.kind)()
        except Stopped:
            self.stopped = True
        except Exception as error:
            if failed_with(error, E.CANCELLED):
                self.stopped = True
            else:
                self.errors.append((None, explain(error)))
        self.running = False
        if self.done:
            self.done(self)

    @property
    def fraction(self):
        if self.total:
            return min(1, (self.finished + self._part) / self.total)
        return self.files_done / self.files if self.files else 0

    def do_convert(self):
        """`convert` is ([(source path, new path)], options for video.convert)."""
        pairs, options = self.convert
        self.files = len(pairs)
        for source, target in pairs:
            self.check()
            self.current = os.path.basename(target)
            try:
                made = Gio.File.new_for_path(video.convert(source, target, check=self.check, **options))
                self.made.append(made)
                self.undo.append(("made", made))
            except (OSError, RuntimeError, ValueError) as error:
                self.errors.append((Gio.File.new_for_path(source), explain(error)))
            self.files_done += 1

    def fail(self, file, error):
        if failed_with(error, E.CANCELLED):
            raise Stopped
        self.errors.append((file, explain(error)))

    # Copy and move

    def measure(self, file):
        self.check()
        try:
            info = file.query_info(BASIC, NOFOLLOW, self.cancellable)
            self.files += 1
            if info.get_file_type() == Gio.FileType.DIRECTORY:
                for child, _ in children(file, self.cancellable):
                    self.measure(child)
            elif info.get_file_type() == Gio.FileType.REGULAR:
                self.total += info.get_size()
        except GLib.Error as error:
            if failed_with(error, E.CANCELLED):
                raise Stopped
            # Reported when the copy itself reaches it.

    def copy_tree(self, source, target, everything=False):
        """Copies one item. Problems inside a folder are recorded and the rest continues; returns False if there were any."""
        self.check()
        info = source.query_info(BASIC + ",standard::symlink-target", NOFOLLOW, self.cancellable)
        kind, self.current = info.get_file_type(), info.get_display_name()
        whole = True
        if kind == Gio.FileType.DIRECTORY:
            target.make_directory(self.cancellable)
            for child, _ in children(source, self.cancellable):
                try:
                    whole = self.copy_tree(child, target.get_child(child.get_basename()), everything) and whole
                except GLib.Error as error:
                    self.fail(child, error)
                    whole = False
            try:  # Last, so a read-only folder can still be filled.
                source.copy_attributes(target, Gio.FileCopyFlags.NOFOLLOW_SYMLINKS | Gio.FileCopyFlags.ALL_METADATA, self.cancellable)
            except GLib.Error:
                pass
        elif kind == Gio.FileType.SYMBOLIC_LINK:
            target.make_symbolic_link(info.get_symlink_target(), self.cancellable)
        elif kind == Gio.FileType.SPECIAL:
            raise GLib.Error.new_literal(Gio.io_error_quark(), "Devices, pipes and sockets can’t be copied.", E.NOT_SUPPORTED)
        else:
            flags = Gio.FileCopyFlags.NOFOLLOW_SYMLINKS
            if everything:
                flags |= Gio.FileCopyFlags.ALL_METADATA

            def progress(done, _total, *_):
                self._part = done
            source.copy(target, flags, self.cancellable, progress)
            self._part = 0
            self.finished += info.get_size()
        self.files_done += 1
        return whole

    def matches(self, source, target):
        """Every item is there with the same type and size."""
        self.check()
        a, b = source.query_info(BASIC, NOFOLLOW, None), target.query_info(BASIC, NOFOLLOW, None)
        if a.get_file_type() != b.get_file_type():
            return False
        if a.get_file_type() == Gio.FileType.DIRECTORY:
            return {c.get_basename() for c, _ in children(source)} == {c.get_basename() for c, _ in children(target)} and all(
                self.matches(child, target.get_child(child.get_basename())) for child, _ in children(source))
        return a.get_file_type() != Gio.FileType.REGULAR or a.get_size() == b.get_size()

    def put_in_place(self, part, target, replacing):
        """Gives a finished item its real name, setting aside what it replaces."""
        if not replacing:
            rename_to(part, target)
            return
        try:
            self.undo.append(trash(target))
            rename_to(part, target)
        except GLib.Error as error:
            if not failed_with(error, E.NOT_SUPPORTED):
                raise
            old = hidden_name(target.get_parent())
            rename_to(target, old)
            try:
                rename_to(part, target)
            except GLib.Error:
                rename_to(old, target)
                raise
            remove(old)
            self.undo.append(("lost", target))

    def decide(self, source, target):
        folders = kind_of(source) == Gio.FileType.DIRECTORY == kind_of(target)
        if folders in self.choice:
            return self.choice[folders]
        choice, always = self.ask(source, target, folders) if self.ask else ("skip", False)
        if choice == "stop":
            self.cancel()
            raise Stopped
        if always:
            self.choice[folders] = choice
        return choice

    def transfer(self, source, folder, moving, name=None):
        self.check()
        name = name or source.get_basename()
        target, replacing = folder.get_child(name), False
        if folder.equal(source) or folder.has_prefix(source):
            raise RuntimeError(f"“{label(source)}” can’t be put inside itself.")
        if target.equal(source):
            if moving:
                return
            target = folder.get_child(free_name(folder, name))
        elif exists(target) or kind_of(target) != Gio.FileType.UNKNOWN:
            choice = self.decide(source, target)
            if choice == "skip":
                self.kept += 1
                return
            if choice == "merge":
                self.merge(source, target, moving)
                return
            if choice == "both":
                target = folder.get_child(free_name(folder, name))
            else:
                if source.has_prefix(target):
                    raise RuntimeError(f"“{label(source)}” is inside the folder it would replace.")
                replacing = True
        part = hidden_name(folder)
        if moving:
            try:
                rename_to(source, part if replacing else target)
                if replacing:
                    try:
                        self.put_in_place(part, target, True)
                    except GLib.Error:
                        rename_to(part, source)
                        raise
                self.undo.append(("moved", source, target))
                self.made.append(target)
                self.files_done += 1
                return
            except GLib.Error as error:
                if not failed_with(error, E.NOT_SUPPORTED, E.WOULD_RECURSE, E.WOULD_MERGE):
                    raise
        try:
            if not self.files:
                self.measure(source)
            whole = self.copy_tree(source, part, moving)
            if moving and whole and not self.matches(source, part):
                raise RuntimeError(f"The copy of “{label(source)}” didn’t match, so the original was left alone.")
            self.put_in_place(part, target, replacing)
        except BaseException:
            try:
                if kind_of(part) != Gio.FileType.UNKNOWN:
                    remove(part)
            except GLib.Error:
                pass
            raise
        self.made.append(target)
        if moving and whole:
            try:
                remove(source)
                self.undo.append(("moved", source, target))
            except GLib.Error as error:
                self.undo.append(("made", target))
                self.fail(source, RuntimeError(f"Copied, but the original couldn’t be removed: {explain(error)}"))
        else:
            self.undo.append(("made", target))
            if moving:
                self.errors.append((source, "Some files couldn’t be copied, so the original was left alone."))

    def merge(self, source, target, moving):
        """Adds what is missing. Files that are already there stay as they are."""
        for child, info in list(children(source, self.cancellable)):
            there = target.get_child(child.get_basename())
            if kind_of(there) == Gio.FileType.UNKNOWN:
                try:
                    self.transfer(child, target, moving)
                except (GLib.Error, RuntimeError) as error:
                    self.fail(child, error)
            elif info.get_file_type() == Gio.FileType.DIRECTORY == kind_of(there):
                self.merge(child, there, moving)
            else:
                self.kept += 1
        if moving:
            try:  # Only goes if it is now empty.
                source.delete(None)
                self.undo.append(("emptied", source))
            except GLib.Error:
                pass

    def each(self, action):
        for file in self.sources:
            self.check()
            self.current = file.get_basename() or ""
            try:
                action(file)
            except Stopped:
                raise
            except (GLib.Error, RuntimeError, OSError, ValueError) as error:
                self.fail(file, error)

    def do_copy(self):
        for file in self.sources:
            self.measure(file)
        self.each(lambda file: self.transfer(file, self.dest, False))

    def do_move(self):
        self.each(lambda file: self.transfer(file, self.dest, True))

    # Trash and delete

    def do_trash(self):
        self.files = len(self.sources)

        def action(file):
            try:
                self.undo.append(trash(file, self.cancellable))
            except GLib.Error as error:
                if not failed_with(error, E.NOT_SUPPORTED):
                    raise
                self.no_trash.append(file)
            self.files_done += 1
        self.each(action)

    def do_delete(self):
        self.files = len(self.sources)

        def action(file):
            remove(file, self.cancellable)
            self.files_done += 1
        self.each(action)

    def do_restore(self):
        """Sources are items in trash:///."""
        def action(file):
            path = file.query_info("trash::orig-path", NOFOLLOW, None).get_attribute_byte_string("trash::orig-path")
            if not path:
                raise RuntimeError("The Trash doesn’t say where this came from.")
            self.put_back(file, None, Gio.File.new_for_path(path))
        self.each(action)

    def put_back(self, trashed, note, original):
        """`note` is the .trashinfo file to clear away, when the item was found on disk."""
        folder = original.get_parent()
        if not exists(folder):
            folder.make_directory_with_parents(None)
        target = folder.get_child(free_name(folder, original.get_basename(), "restored"))
        trashed.move(target, Gio.FileCopyFlags.NOFOLLOW_SYMLINKS | Gio.FileCopyFlags.ALL_METADATA, self.cancellable, None)
        if note:
            os.unlink(note)
        self.made.append(target)

    # Rename and undo

    def do_rename(self):
        """`dest` is the list of new names, already checked. Goes through hidden names so files can swap names."""
        steps = [(file, file.get_parent().get_child(name)) for file, name in zip(self.sources, self.dest) if file.get_basename() != name]
        rename_all(steps)
        self.undo = [("batch", [(new, old) for old, new in steps])]
        self.made = [new for _, new in steps]

    def do_undo(self):
        """`dest` is an earlier job's undo list."""
        # Found before anything changes: undoing a replacement puts a second item with the same original path in the Trash.
        found = {id(step): find_in_trash(step[1], step[2]) for step in self.dest if step[0] == "trashed"}
        for step in reversed(self.dest):
            self.check()
            what, file = step[0], step[1]
            try:
                if what == "made":
                    file.trash(None)
                elif what == "moved":
                    if kind_of(file) != Gio.FileType.UNKNOWN:
                        raise RuntimeError(f"Something else is now where “{label(step[2])}” was.")
                    if not exists(file.get_parent()):
                        file.get_parent().make_directory_with_parents(None)
                    back = Job("move", "", [], None)
                    back.cancellable = self.cancellable
                    back.transfer(step[2], file.get_parent(), True, file.get_basename())
                    self.errors += back.errors
                    self.made.append(file)
                elif what == "trashed":
                    if not found[id(step)]:
                        raise RuntimeError(f"“{file.get_basename()}” is no longer in the Trash.")
                    self.put_back(*found[id(step)], file)
                elif what == "batch":
                    rename_all(file)
                    self.made += [new for _, new in file]
                elif what == "emptied":
                    if not exists(file):
                        file.make_directory(None)
                elif what == "lost":
                    raise RuntimeError(f"The old “{file.get_basename()}” is gone, because its server has no Trash.")
            except GLib.Error as error:
                if what == "made" and failed_with(error, E.NOT_SUPPORTED):
                    self.errors.append((file, "This server has no Trash, so the copy was left there."))
                else:
                    self.fail(file, error)
            except RuntimeError as error:
                self.fail(file, error)


def rename_all(steps):
    done, parked = [], []
    try:
        if len(steps) == 1 or not {new.get_uri() for _, new in steps} & {old.get_uri() for old, _ in steps}:
            parked = [(old, old, new) for old, new in steps]
        else:
            for old, new in steps:
                part = hidden_name(old.get_parent())
                rename_to(old, part)
                parked.append((old, part, new))
        for old, part, new in parked:
            rename_to(part, new)
            done.append((old, new))
    except GLib.Error:
        # Put every file back under the name it had.
        for old, new in reversed(done):
            rename_to(new, hidden := hidden_name(old.get_parent()))
            parked = [(o, hidden if o.equal(old) else p, n) for o, p, n in parked]
        for old, part, _ in parked:
            if not part.equal(old) and kind_of(part) != Gio.FileType.UNKNOWN:
                rename_to(part, old)
        raise


def stamp(path):
    info = os.lstat(path)
    return info.st_mtime_ns, info.st_size


def trash(file, cancellable=None):
    """Trashes a file and returns the undo step for it."""
    path = file.get_path()
    mark = stamp(path) if path and file.is_native() else None
    file.trash(cancellable)
    return "trashed", file, mark


def find_in_trash(original, mark):
    """(the trashed file, its .trashinfo path), or None. Reads the Trash folders themselves (freedesktop.org Trash spec),
    because trash:/// can miss an item that was trashed, restored and trashed again."""
    path, best = original.get_path(), None
    if not path:
        return None
    folders, top = [(os.path.join(GLib.get_user_data_dir(), "Trash"), "/")], os.path.dirname(path)
    while top != "/" and not os.path.ismount(top):
        top = os.path.dirname(top)
    folders += [(os.path.join(top, f".Trash-{os.getuid()}"), top), (os.path.join(top, ".Trash", str(os.getuid())), top)]
    for folder, base in folders:
        try:
            notes = [entry.path for entry in os.scandir(os.path.join(folder, "info")) if entry.name.endswith(".trashinfo")]
        except OSError:
            continue
        for note in notes:
            try:
                with open(note) as handle:
                    fields = dict(line.rstrip("\n").split("=", 1) for line in handle if "=" in line)
                item = os.path.join(folder, "files", os.path.basename(note)[:-len(".trashinfo")])
                if os.path.join(base, unquote(fields.get("Path", ""))) != path or mark and stamp(item) != tuple(mark):
                    continue
            except (OSError, UnicodeDecodeError):
                continue
            when = fields.get("DeletionDate", "")
            if best is None or when >= best[0]:
                best = when, item, note
    return (Gio.File.new_for_path(best[1]), best[2]) if best else None
