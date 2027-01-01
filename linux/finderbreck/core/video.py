"""Video conversion through ffmpeg, with safe staging, cancellation and validation."""
import json
import os
import shutil
import subprocess
import time
import uuid

VIDEO_EXTENSIONS = frozenset({
    "mov", "mp4", "m4v", "webm", "mkv", "avi", "flv", "wmv", "mts", "m2ts", "ts", "3gp", "ogv",
})

# (key, label, extension, audio_only, supports_codec, supports_mute, supports_faststart)
FORMATS = [
    ("mp4", "MP4", "mp4", False, True, True, True),
    ("mov", "MOV", "mov", False, True, True, True),
    ("m4v", "M4V", "m4v", False, False, True, True),
    ("webm", "WebM", "webm", False, False, True, False),
    ("gif", "GIF", "gif", False, False, False, False),
    ("m4a", "M4A Audio", "m4a", True, False, False, False),
]
FORMAT_BY_KEY = {row[0]: row for row in FORMATS}

# (key, label, max_long, max_short, gif_width)
RESOLUTIONS = [
    ("original", "Original", None, None, 800),
    ("1080p", "1080p", 1920, 1080, 720),
    ("720p", "720p", 1280, 720, 640),
    ("compact", "Compact (480p)", 854, 480, 480),
]
RESOLUTION_BY_KEY = {row[0]: row for row in RESOLUTIONS}

CODECS = [("h264", "H.264"), ("hevc", "HEVC")]


def is_video(name):
    _, ext = os.path.splitext(name)
    return ext.lstrip(".").lower() in VIDEO_EXTENSIONS


def find_ffmpeg():
    return shutil.which("ffmpeg")


# Oracle Linux has no ffmpeg of its own, and the ffmpeg-free in EPEL can't read or make H.264. RPM Fusion's can.
INSTALL = (
    "sudo dnf install https://dl.fedoraproject.org/pub/epel/epel-release-latest-10.noarch.rpm https://mirrors.rpmfusion.org/free/el/rpmfusion-free-release-10.noarch.rpm\n"
    "sudo dnf install ffmpeg --allowerasing"
)


def encoders():
    """Names of the encoders the installed ffmpeg has. Empty without ffmpeg."""
    ffmpeg = find_ffmpeg()
    if not ffmpeg:
        return frozenset()
    try:
        out = subprocess.run([ffmpeg, "-hide_banner", "-encoders"], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, stdin=subprocess.DEVNULL, timeout=10).stdout
    except (OSError, subprocess.SubprocessError):
        return frozenset()
    rows = (line.split() for line in out.decode("utf-8", "replace").splitlines())
    return frozenset(row[1] for row in rows if len(row) > 2)


def needed_encoder(fmt, codec="h264"):
    if fmt in ("mp4", "mov") and codec == "hevc":
        return "libx265"
    return {"webm": "libvpx-vp9", "gif": "gif", "m4a": "aac"}.get(fmt, "libx264")


def can_make(fmt, codec, available):
    """An ffmpeg without libx264 is the cut-down one, which can't read most videos either."""
    return "libx264" in available and needed_encoder(fmt, codec) in available


def find_ffprobe():
    return shutil.which("ffprobe")


def probe(path):
    """Returns (width, height, duration_seconds) for a local video, or None if unavailable."""
    ffprobe = find_ffprobe()
    if not ffprobe or not path or not os.path.isfile(path):
        return None
    try:
        out = subprocess.check_output(
            [ffprobe, "-v", "error", "-select_streams", "v:0",
             "-show_entries", "stream=width,height:format=duration",
             "-of", "json", path],
            stderr=subprocess.DEVNULL,
            timeout=4,
        )
        data = json.loads(out.decode("utf-8", "replace"))
        streams = data.get("streams") or []
        width = int(streams[0]["width"]) if streams and streams[0].get("width") else None
        height = int(streams[0]["height"]) if streams and streams[0].get("height") else None
        raw_dur = (data.get("format") or {}).get("duration")
        duration = float(raw_dur) if raw_dur is not None else None
        if width or duration:
            return width, height, duration
    except (OSError, ValueError, KeyError, subprocess.SubprocessError):
        return None
    return None


def format_duration(seconds):
    if seconds is None or seconds <= 0:
        return ""
    total = int(round(seconds))
    h, rem = divmod(total, 3600)
    m, s = divmod(rem, 60)
    return f"{h}:{m:02d}:{s:02d}" if h else f"{m}:{s:02d}"


def destination_name(source_name, fmt):
    _, _, ext, *_ = FORMAT_BY_KEY[fmt]
    stem, old_ext = os.path.splitext(source_name)
    suffix = " converted" if old_ext.lstrip(".").lower() == ext else ""
    return f"{stem}{suffix}.{ext}"


def preview(sources, destination, fmt="mp4"):
    """Validates sources and returns (pairs, problems) where pairs is [(src, dst)] and problems maps index -> reason."""
    if fmt not in FORMAT_BY_KEY:
        raise ValueError(f"Unknown format: {fmt}")
    pairs, problems, reserved = [], {}, set()
    for index, src in enumerate(sources):
        base = os.path.basename(src)
        dst = os.path.join(destination, destination_name(base, fmt))
        pairs.append((src, dst))
        if os.path.islink(src) or not os.path.isfile(src):
            problems[index] = "Not a regular file"
        elif not is_video(base):
            problems[index] = "Not a supported video"
        elif os.path.getsize(src) == 0:
            problems[index] = "File is empty"
        elif os.path.lexists(dst):
            problems[index] = "Already exists"
        elif dst in reserved:
            problems[index] = "Duplicate output name"
        reserved.add(dst)
    return pairs, problems


def _scale_filter(resolution):
    _, _, max_long, max_short, _ = RESOLUTION_BY_KEY[resolution]
    if not max_long or not max_short:
        return None
    return (
        f"scale='if(gte(iw,ih),min({max_long},iw),min({max_short},iw))':"
        f"'if(gte(iw,ih),min({max_short},ih),min({max_long},ih))':"
        f"force_original_aspect_ratio=decrease:force_divisible_by=2"
    )


def build_command(ffmpeg, source, staging, fmt="mp4", resolution="original", codec="h264", strip_audio=False, optimize_web=True):
    if fmt not in FORMAT_BY_KEY:
        raise ValueError(f"Unknown format: {fmt}")
    if resolution not in RESOLUTION_BY_KEY:
        raise ValueError(f"Unknown resolution: {resolution}")

    args = [ffmpeg, "-y", "-nostdin", "-hide_banner", "-loglevel", "error", "-i", source]
    if fmt in ("mp4", "mov", "m4v"):
        vf = _scale_filter(resolution)
        if vf:
            args += ["-vf", vf]
        if fmt in ("mp4", "mov") and codec == "hevc":
            args += ["-c:v", "libx265", "-crf", "24", "-preset", "medium", "-tag:v", "hvc1", "-pix_fmt", "yuv420p"]
        else:
            crf = "25" if resolution == "compact" else "20"
            args += ["-c:v", "libx264", "-crf", crf, "-preset", "medium", "-pix_fmt", "yuv420p"]
        args += ["-an"] if strip_audio else ["-c:a", "aac", "-b:a", "192k"]
        if optimize_web:
            args += ["-movflags", "+faststart"]
    elif fmt == "webm":
        vf = _scale_filter(resolution)
        if vf:
            args += ["-vf", vf]
        crf = "35" if resolution == "compact" else "30"
        args += ["-c:v", "libvpx-vp9", "-crf", crf, "-b:v", "0", "-row-mt", "1", "-pix_fmt", "yuv420p"]
        args += ["-an"] if strip_audio else ["-c:a", "libopus", "-b:a", "128k"]
    elif fmt == "gif":
        max_w = RESOLUTION_BY_KEY[resolution][4]
        vf = (
            f"fps=12,scale='min({max_w},iw)':-1:flags=lanczos,"
            f"split[s0][s1];[s0]palettegen=stats_mode=diff[p];[s1][p]paletteuse=dither=bayer:bayer_scale=5"
        )
        args += ["-vf", vf, "-loop", "0"]
    elif fmt == "m4a":
        args += ["-vn", "-c:a", "aac", "-b:a", "192k"]

    args.append(staging)
    return args


def convert(source, destination, fmt="mp4", resolution="original", codec="h264", strip_audio=False, optimize_web=True, check=None):
    """Converts one local video file into destination without overwriting existing files."""
    ffmpeg = find_ffmpeg()
    if not ffmpeg:
        raise RuntimeError("Video conversion needs ffmpeg, which isn’t installed.")
    if os.path.islink(source) or not os.path.isfile(source):
        raise ValueError(f"“{os.path.basename(source)}” is not a regular file.")
    if os.path.getsize(source) == 0:
        raise ValueError(f"“{os.path.basename(source)}” is empty.")
    if os.path.lexists(destination):
        raise FileExistsError(f"“{os.path.basename(destination)}” already exists.")
    if check:
        check()

    _, _, ext, *_ = FORMAT_BY_KEY[fmt]
    folder = os.path.dirname(destination)
    staging = os.path.join(folder, f".finderbreck-video-{uuid.uuid4().hex}.{ext}")
    cmd = build_command(ffmpeg, source, staging, fmt=fmt, resolution=resolution, codec=codec, strip_audio=strip_audio, optimize_web=optimize_web)

    proc = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    try:
        while proc.poll() is None:
            if check:
                try:
                    check()
                except BaseException:
                    proc.terminate()
                    try:
                        proc.wait(timeout=3)
                    except subprocess.TimeoutExpired:
                        proc.kill()
                        proc.wait()
                    raise
            time.sleep(0.1)
        stderr = (proc.stderr.read() if proc.stderr else b"").decode("utf-8", "replace").strip()
        if proc.returncode != 0:
            raise RuntimeError(f"ffmpeg failed: {stderr}" if stderr else "Video conversion failed.")
        if not os.path.exists(staging):
            raise RuntimeError("Video conversion produced no output file.")
        if os.path.lexists(destination):
            raise FileExistsError(f"“{os.path.basename(destination)}” already exists.")
        os.rename(staging, destination)
        return destination
    except BaseException:
        try:
            if os.path.exists(staging):
                os.unlink(staging)
        except OSError:
            pass
        raise
    finally:
        if proc.stderr:
            proc.stderr.close()
