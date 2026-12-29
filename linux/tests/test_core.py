import os, shutil, stat, sys, tarfile, tempfile, time, unittest, zipfile
sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
from gi.repository import Gio
from finderbreck.core import archive, ops, paths, rename, search, servers

F = Gio.File.new_for_path


class Paths(unittest.TestCase):
    def test_formats(self):
        p = "/home/dan/My Files/it's.png"
        f = lambda s, **k: paths.format_path(p, s, home="/home/dan", **k)
        self.assertEqual(f("terminal"), "/home/dan/My\\ Files/it\\'s.png")
        self.assertEqual(f("shell"), "'/home/dan/My Files/it'\\''s.png'")
        self.assertEqual(f("tilde"), "~/My Files/it's.png")
        self.assertEqual(f("uri"), "file:///home/dan/My%20Files/it%27s.png")
        self.assertEqual(f("stem"), "it's")
        self.assertEqual(f("relative", base="/home/dan"), "My Files/it's.png")
        self.assertEqual(f("css", base="/home/dan"), "url('./My Files/it's.png')")
        self.assertEqual(f("posix", uri="smb://danlinux/x/it's.png"), "smb://danlinux/x/it's.png")
        self.assertEqual(paths.split_name("a.tar.gz"), ("a", ".tar.gz")); self.assertEqual(paths.split_name(".bashrc"), (".bashrc", ""))

    def test_servers(self):
        for typed, want in {"smb://danlinux": "smb://danlinux/", "danlinux": "smb://danlinux/", "\\\\win\\My Docs": "smb://win/My%20Docs", "//nas/music": "smb://nas/music",
                            "CIFS://nas/a": "smb://nas/a", "ssh://dan@box": "sftp://dan@box/", "smb://dan:secret@nas/x": "smb://dan@nas/x", "192.168.1.5/share": "smb://192.168.1.5/share",
                            "sftp://box:2222/home": "sftp://box:2222/home", "smb://nas/My%20Files": "smb://nas/My%20Files"}.items():
            self.assertEqual(servers.parse(typed), want, typed)
        for bad in ("", "/etc", "~/x", "gopher://x", "two words", "smb://"):
            self.assertRaises(ValueError, servers.parse, bad)
        self.assertEqual(servers.display("smb://danlinux/My%20Files"), "My Files on danlinux")

    def test_rename_names(self):
        self.assertEqual(rename.new_names(["IMG_1.JPG", "IMG_2.JPG"], find="img_", replace="trip "), ["trip 1.JPG", "trip 2.JPG"])
        self.assertEqual(rename.new_names(["a.txt", "b.txt"], base="note", number=True), ["note 01.txt", "note 02.txt"])
        self.assertEqual(rename.new_names(["My Big_File.txt"], case="kebab"), ["my-big-file.txt"])
        self.assertEqual(rename.problems(["a", "b"], ["b", "a"], {"a", "b"}), {})
        self.assertEqual(set(rename.problems(["a", "b", "c"], ["x", "x", "d/"], {"a", "b", "c"})), {1, 2})
        self.assertEqual(rename.problems(["a"], ["z"], {"a", "z"}), {0: "Already taken"})


class Files(unittest.TestCase):
    def setUp(self):
        self.root = tempfile.mkdtemp(dir=os.path.expanduser("~"), prefix="fbtest-")
        self.a, self.b = os.path.join(self.root, "a"), os.path.join(self.root, "b")
        os.mkdir(self.a); os.mkdir(self.b)

    def tearDown(self):
        subprocess_safe(self.root); shutil.rmtree(self.root)

    def write(self, path, text="x"):
        path = os.path.join(self.root, path); os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as h: h.write(text)
        return path

    def read(self, path):
        with open(os.path.join(self.root, path)) as h: return h.read()

    def job(self, kind, sources, dest=None, answer=None, ok=True):
        asked = []
        j = ops.Job(kind, "", [F(s) if isinstance(s, str) else s for s in sources], F(dest) if isinstance(dest, str) else dest,
                    lambda s, t, folders: (asked.append((s.get_basename(), folders)), (answer, False))[1] if answer else ("skip", False))
        j.run(); j.asked = asked
        if ok: self.assertEqual(j.errors, [])
        self.assertEqual([n for d, _, names in os.walk(self.root) for n in names + [d] if ".finderbreck-" in n], [])
        return j

    def listed(self, path):
        """The item as trash:/// lists it, which is how the window sees it."""
        for _ in range(40):
            for item, _i in ops.children(Gio.File.new_for_uri("trash:///")):
                if item.query_info("trash::orig-path", ops.NOFOLLOW, None).get_attribute_byte_string("trash::orig-path") == path: return item
            time.sleep(.1)
        self.fail("not in trash:/// : " + path)

    def undo(self, job, ok=True): return self.job("undo", [], job.undo, ok=ok)

    def test_copy_tree_and_undo(self):
        self.write("a/d/one.txt", "1"); self.write("a/d/sub/two", "22"); os.symlink("one.txt", self.a + "/d/link"); os.chmod(self.a + "/d/sub/two", 0o755); os.chmod(self.a + "/d/sub", 0o555)
        j = self.job("copy", [self.a + "/d"], self.b)
        self.assertEqual(self.read("b/d/sub/two"), "22"); self.assertEqual(os.readlink(self.b + "/d/link"), "one.txt")
        self.assertEqual(stat.S_IMODE(os.stat(self.b + "/d/sub/two").st_mode), 0o755); self.assertEqual(stat.S_IMODE(os.stat(self.b + "/d/sub").st_mode), 0o555)
        self.assertEqual(j.fraction, 1)
        self.undo(j); self.assertFalse(os.path.exists(self.b + "/d")); self.assertTrue(os.path.exists(self.a + "/d/one.txt"))

    def test_copy_beside_itself(self):
        p = self.write("a/x.tar.gz"); self.job("copy", [p], self.a); self.job("copy", [p], self.a)
        self.assertEqual(sorted(os.listdir(self.a)), ["x (copy 2).tar.gz", "x (copy).tar.gz", "x.tar.gz"])

    def test_conflicts(self):
        p = self.write("a/x", "new"); self.write("b/x", "old")
        self.assertEqual(self.job("copy", [p], self.b, "skip").kept, 1); self.assertEqual(self.read("b/x"), "old")
        self.job("copy", [p], self.b, "both"); self.assertEqual(self.read("b/x (copy)"), "new"); self.assertEqual(self.read("b/x"), "old")
        j = self.job("copy", [p], self.b, "replace"); self.assertEqual(self.read("b/x"), "new")
        self.undo(j); self.assertEqual(self.read("b/x"), "old")
        j = self.job("move", [p], self.b, "replace"); self.assertEqual(self.read("b/x"), "new"); self.assertFalse(os.path.exists(p))
        self.undo(j); self.assertEqual(self.read("b/x"), "old"); self.assertEqual(self.read("a/x"), "new")

    def test_merge_keeps_what_is_there(self):
        self.write("a/d/same", "new"); self.write("a/d/extra", "e"); self.write("a/d/s/deep", "d"); self.write("b/d/same", "old"); self.write("b/d/s/other", "o")
        j = self.job("move", [self.a + "/d"], self.b, "merge")
        self.assertEqual((self.read("b/d/same"), self.read("b/d/extra"), self.read("b/d/s/deep"), self.read("a/d/same")), ("old", "e", "d", "new")); self.assertEqual(j.kept, 1)
        self.undo(j); self.assertEqual(self.read("a/d/s/deep"), "d"); self.assertFalse(os.path.exists(self.b + "/d/extra"))

    def test_not_into_itself(self):
        self.write("a/d/x")
        for kind in ("copy", "move"):
            self.assertTrue(self.job(kind, [self.a + "/d"], self.a + "/d", ok=False).errors)
        self.write("b/d/a/keep"); self.assertTrue(self.job("move", [self.b + "/d/a"], self.b, ok=False).made)
        self.write("a/n/n/k"); self.assertTrue(self.job("copy", [self.a + "/n/n"], self.a, "replace", ok=False).errors); self.assertTrue(os.path.exists(self.a + "/n/n/k"))

    def test_move_across_disks(self):
        other = tempfile.mkdtemp(dir="/dev/shm")
        try:
            self.write("a/d/one", "1" * 5000); os.symlink("/etc/passwd", self.a + "/d/l")
            j = self.job("move", [self.a + "/d"], other); self.assertFalse(os.path.exists(self.a + "/d")); self.assertEqual(os.path.getsize(other + "/d/one"), 5000)
            self.undo(j); self.assertEqual(os.path.getsize(self.a + "/d/one"), 5000); self.assertEqual(os.listdir(other), [])
            os.mkfifo(self.a + "/d/pipe"); j = self.job("move", [self.a + "/d"], other, ok=False)
            self.assertTrue(j.errors); self.assertTrue(os.path.exists(self.a + "/d/one")); self.assertTrue(os.path.exists(other + "/d/one"))
        finally: shutil.rmtree(other)

    def test_stopping_leaves_nothing(self):
        for i in range(30): self.write(f"a/d/{i}", "z" * 1000)
        j = ops.Job("copy", "", [F(self.a + "/d")], F(self.b)); real = j.copy_tree
        def tree(s, t, e=False):
            if j.files_done > 5: j.cancel()
            return real(s, t, e)
        j.copy_tree = tree; j.run(); self.assertTrue(j.stopped); self.assertEqual(os.listdir(self.b), []); self.assertEqual(j.errors, [])

    def test_unreadable_file_is_reported(self):
        if os.getuid() == 0: self.skipTest("root reads everything")
        self.write("a/d/ok"); os.chmod(self.write("a/d/no"), 0)
        j = self.job("copy", [self.a + "/d"], self.b, ok=False); self.assertEqual(len(j.errors), 1); self.assertTrue(os.path.exists(self.b + "/d/ok"))

    def test_trash_restore_delete(self):
        p = self.write("a/gone.txt", "g"); j = self.job("trash", [p]); self.assertFalse(os.path.exists(p)); self.undo(j); self.assertEqual(self.read("a/gone.txt"), "g")
        p = self.write("a/back.txt", "g"); self.job("trash", [p]); self.write("a/back.txt", "newer"); self.job("restore", [self.listed(p)]); self.assertEqual(self.read("a/back (restored).txt"), "g"); p = self.write("a/again.txt", "g")
        self.job("trash", [p]); self.listed(p)
        self.write("a/tree/x/y"); outside = self.write("b/safe"); os.symlink(self.b, self.a + "/tree/link"); self.job("delete", [self.a + "/tree"]); self.assertFalse(os.path.exists(self.a + "/tree")); self.assertTrue(os.path.exists(outside))
        self.write("a/t2/x/y"); self.job("trash", [self.a + "/t2"]); self.job("delete", [self.listed(self.a + "/t2")]); self.assertIsNone(ops.find_in_trash(F(self.a + "/t2"), None))

    def test_rename_swap_and_undo(self):
        one, two = self.write("a/1", "one"), self.write("a/2", "two")
        j = self.job("rename", [one, two], ["2", "1"]); self.assertEqual((self.read("a/1"), self.read("a/2")), ("two", "one")); self.undo(j); self.assertEqual(self.read("a/1"), "one")
        self.write("a/taken", "t"); j = self.job("rename", [one, two], ["2", "taken"], ok=False); self.assertTrue(j.errors); self.assertEqual((self.read("a/1"), self.read("a/2"), self.read("a/taken")), ("one", "two", "t"))

    def test_archives(self):
        self.write("a/d/x.txt", "hello"); os.chmod(self.write("a/d/run.sh", "#!"), 0o755)
        for ext in (".zip", ".tar.gz"):
            made = archive.compress([self.a + "/d"], self.b, "d" + ext); out = archive.extract(made, self.b); self.assertEqual(self.read(out + "/x.txt"), "hello"); self.assertTrue(os.access(out + "/run.sh", os.X_OK)); self.assertTrue(archive.can_extract(made)); shutil.rmtree(out)
        with zipfile.ZipFile(self.b + "/evil.zip", "w") as z: z.writestr("../evil", "x"); z.writestr("fine", "y")
        self.assertRaises(ValueError, archive.extract, self.b + "/evil.zip", self.b); self.assertFalse(os.path.exists(self.root + "/evil"))
        with tarfile.open(self.b + "/evil.tar", "w") as t: i = tarfile.TarInfo("../evil"); t.addfile(i)
        self.assertRaises(ValueError, archive.extract, self.b + "/evil.tar", self.b); self.assertFalse(any(n.startswith(".finder") for n in os.listdir(self.b)))

    def test_search(self):
        self.write("a/Report Final.pdf"); self.write("a/deep/report.txt", "the NEEDLE is here"); self.write("a/.hidden/report"); os.symlink(self.root, self.a + "/loop"); old = self.write("a/old report.txt"); os.utime(old, (1, 1))
        names = lambda **k: sorted(os.path.basename(p) for p, _ in search.search(self.a, **k))
        self.assertEqual(names(name="report"), ["Report Final.pdf", "old report.txt", "report.txt"]); self.assertEqual(names(name="*.PDF"), ["Report Final.pdf"]); self.assertEqual(names(text="needle"), ["report.txt"])
        self.assertEqual(names(name="report", days=2), ["Report Final.pdf", "report.txt"]); self.assertEqual(names(kind="folder"), ["deep"]); self.assertEqual(len(names(name="report", hidden=True)), 4)


def subprocess_safe(root):
    for folder, _, _ in os.walk(root): os.chmod(folder, 0o755)


if __name__ == "__main__":
    unittest.main()
