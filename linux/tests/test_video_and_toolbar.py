import os
import shutil
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
from finderbreck.core import toolbar_colors, video


class VideoCoreTests(unittest.TestCase):
    def setUp(self):
        self.root = tempfile.mkdtemp(prefix="fb-linux-video-")

    def tearDown(self):
        shutil.rmtree(self.root, ignore_errors=True)

    def _make_sample_mov(self, name="clip.mov"):
        ffmpeg = video.find_ffmpeg()
        if not ffmpeg:
            self.skipTest("ffmpeg not installed")
        if "libx264" not in video.encoders():
            self.skipTest("this ffmpeg can't make H.264")
        path = os.path.join(self.root, name)
        subprocess.check_call(
            [
                ffmpeg, "-y", "-nostdin", "-hide_banner", "-loglevel", "error",
                "-f", "lavfi", "-i", "color=c=0xE63080:s=160x96:d=0.4:r=20",
                "-f", "lavfi", "-i", "sine=frequency=440:duration=0.4",
                "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac",
                path,
            ]
        )
        return path

    def test_extensions_and_naming(self):
        self.assertTrue(video.is_video("screen.MOV"))
        self.assertTrue(video.is_video("demo.mkv"))
        self.assertFalse(video.is_video("photo.png"))
        self.assertEqual(video.destination_name("demo.mov", "mp4"), "demo.mp4")
        self.assertEqual(video.destination_name("demo.mov", "mov"), "demo converted.mov")
        self.assertEqual(video.destination_name("demo.mov", "m4a"), "demo.m4a")
        self.assertEqual(video.format_duration(75), "1:15")
        self.assertEqual(video.format_duration(3665), "1:01:05")

    def test_preview_guardrails(self):
        good = os.path.join(self.root, "clip.mov")
        with open(good, "wb") as h:
            h.write(b"fake-bytes")
        empty = os.path.join(self.root, "empty.mov")
        open(empty, "wb").close()
        txt = os.path.join(self.root, "notes.txt")
        with open(txt, "w") as h:
            h.write("hi")
        link = os.path.join(self.root, "link.mov")
        os.symlink(good, link)

        pairs, problems = video.preview([good, empty, txt, link], self.root, "mp4")
        self.assertEqual(len(pairs), 4)
        self.assertNotIn(0, problems)
        self.assertEqual(problems[1], "File is empty")
        self.assertEqual(problems[2], "Not a supported video")
        self.assertEqual(problems[3], "Not a regular file")

        # Existing destination collision
        existing = os.path.join(self.root, "clip.mp4")
        with open(existing, "wb") as h:
            h.write(b"keep")
        _, collision = video.preview([good], self.root, "mp4")
        self.assertEqual(collision[0], "Already exists")

    def test_needed_encoder(self):
        self.assertEqual(video.needed_encoder("mp4"), "libx264")
        self.assertEqual(video.needed_encoder("mov", "hevc"), "libx265")
        self.assertEqual(video.needed_encoder("m4v", "hevc"), "libx264")
        self.assertEqual(video.needed_encoder("webm", "hevc"), "libvpx-vp9")

    def test_cut_down_ffmpeg_is_not_enough(self):
        self.assertFalse(video.can_make("webm", "h264", {"libvpx-vp9", "libopenh264"}))
        self.assertFalse(video.can_make("mp4", "hevc", {"libx264"}))
        self.assertTrue(video.can_make("webm", "h264", {"libx264", "libvpx-vp9"}))

    def test_conversion_job_keeps_going_after_a_bad_file(self):
        from finderbreck.core import ops
        good = self._make_sample_mov("good.mov")
        bad = os.path.join(self.root, "bad.mov")
        with open(bad, "wb") as h:
            h.write(b"not a video")
        pairs, problems = video.preview([bad, good], self.root, "mp4")
        self.assertFalse(problems)
        job = ops.Job("convert", "Converting", [])
        job.convert = (pairs, {"fmt": "mp4", "resolution": "720p", "codec": "h264"})
        job.run()
        self.assertEqual([f.get_basename() for f in job.made], ["good.mp4"])
        self.assertEqual([f.get_basename() for f, _ in job.errors], ["bad.mov"])
        self.assertEqual((len(job.undo), job.fraction), (1, 1))

    def test_real_mov_conversions_and_mute(self):
        src = self._make_sample_mov("clip.mov")

        info = video.probe(src)
        self.assertIsNotNone(info)
        self.assertEqual(info[0], 160)
        self.assertEqual(info[1], 96)

        for fmt in ("mp4", "mov", "m4v", "webm", "gif", "m4a"):
            dst = os.path.join(self.root, video.destination_name("clip.mov", fmt))
            out = video.convert(src, dst, fmt=fmt, resolution="compact")
            self.assertEqual(out, dst)
            self.assertTrue(os.path.isfile(dst))
            self.assertGreater(os.path.getsize(dst), 100)
            # Ensure no leftover staging files
            self.assertFalse(any(n.startswith(".finderbreck-video-") for n in os.listdir(self.root)))

        # Muted MP4 has no audio streams
        muted = os.path.join(self.root, "clip-muted.mp4")
        video.convert(src, muted, fmt="mp4", strip_audio=True)
        ffprobe = video.find_ffprobe()
        if ffprobe:
            audio = subprocess.check_output(
                [ffprobe, "-v", "error", "-select_streams", "a", "-show_entries", "stream=index", "-of", "csv=p=0", muted]
            ).decode().strip()
            self.assertEqual(audio, "")

        # Refuses overwriting existing file
        with self.assertRaises(FileExistsError):
            video.convert(src, muted, fmt="mp4")


class ToolbarColorTests(unittest.TestCase):
    def test_presets_cover_all_buttons_and_parse(self):
        all_ids = toolbar_colors.TOOLBAR_BUTTON_IDS
        for preset in (toolbar_colors.TOOLBAR_PRESET_COLOR_CODED, toolbar_colors.TOOLBAR_PRESET_BY_ROLE):
            self.assertEqual(set(preset.keys()), all_ids)
            for hx in preset.values():
                self.assertIsNotNone(toolbar_colors.parse_hex(hx), hx)

    def test_css_generation_for_icon_and_button_styles(self):
        icon_css = toolbar_colors.toolbar_css({"new-folder": "#10B981", "unknown-id": "#FFFFFF", "jump": "bad"}, style="icon")
        self.assertIn(".fb .tb-new-folder:not(:checked)", icon_css)
        self.assertNotIn("unknown-id", icon_css)
        self.assertNotIn("tb-jump", icon_css)

        btn_css = toolbar_colors.toolbar_css({"new-folder": "#10B981", "jump": "#F59E0B"}, style="button")
        self.assertIn(".fb .tb-new-folder", btn_css)
        self.assertIn("linear-gradient", btn_css)
        self.assertIn("color: #111115", btn_css)  # High-contrast dark ink on bright Amber

        self.assertEqual(toolbar_colors.toolbar_css({}, style="icon"), "")


if __name__ == "__main__":
    unittest.main()
