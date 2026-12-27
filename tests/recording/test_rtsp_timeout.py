"""Serve synthetic RTSP/TCP on loopback to the actual recorder and ffprobe."""

from contextlib import contextmanager
from http.client import parse_headers
import os
from pathlib import Path
import shutil
import signal
import socket
import struct
import subprocess
from tempfile import TemporaryDirectory
import time
import unittest


ENTRYPOINT = Path(__file__).resolve().parents[2] / "src" / "entrypoint.sh"
BATCH_SIZE = 200
SDP = ("v=0\r\no=- 0 0 IN IP4 127.0.0.1\r\ns=fixture\r\nt=0 0\r\n"
       "m=video 0 RTP/AVP 96\r\na=rtpmap:96 MP4V-ES/90000\r\na=control:trackID=1\r\n")


def start_stream(client, frame):
    client.settimeout(5)
    with client.makefile("rb") as reader:
        for method, reply in (
            ("OPTIONS", "Public: OPTIONS, DESCRIBE, SETUP, PLAY, TEARDOWN\r\n\r\n"),
            ("DESCRIBE", f"Content-Type: application/sdp\r\nContent-Length: {len(SDP)}\r\n\r\n{SDP}"),
            ("SETUP", "Transport: RTP/AVP/TCP;unicast;interleaved=0-1\r\nSession: 42\r\n\r\n"),
            ("PLAY", "Session: 42\r\n\r\n"),
        ):
            if not reader.readline().startswith(method.encode() + b" "):
                raise AssertionError(f"expected RTSP {method}")
            seq = parse_headers(reader)["CSeq"]
            client.sendall(f"RTSP/1.0 200 OK\r\nCSeq: {seq}\r\n{reply}".encode())
    client.sendall(packets(frame, 0))


def packets(frame, start):
    # TCP channel 0, RTP v2 with marker bit + payload type 96. One frame per
    # packet at 25 fps on a 90 kHz clock, enough for FFmpeg to finish probing.
    header = b"$\x00" + struct.pack("!HBB", 12 + len(frame), 0x80, 0x80 | 96)
    return b"".join(header + struct.pack("!HII", n, n * 3600, 1) + frame
                    for n in range(start, start + BATCH_SIZE))


@unittest.skipUnless(shutil.which("ffmpeg") and shutil.which("ffprobe"), "requires FFmpeg")
class RtspTimeoutTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.frame = subprocess.check_output([
            "ffmpeg", "-v", "error", "-f", "lavfi", "-i", "color=black:size=64x64",
            "-frames:v", "1", "-c:v", "mpeg4", "-f", "m4v", "-",
        ], timeout=10)

    @contextmanager
    def recording(self, *args):
        with TemporaryDirectory() as directory, socket.socket() as server:
            server.bind(("127.0.0.1", 0))
            server.listen()
            server.settimeout(10)
            url = f"rtsp://127.0.0.1:{server.getsockname()[1]}/private-fixture"
            root = Path(directory)
            script = root / "entrypoint.sh"
            self.videos = root / "videos"
            script.write_text(ENTRYPOINT.read_text().replace("/videos", str(self.videos)))
            # Keep both media programs real even on hosts without GNU coreutils.
            for name, body in (
                ("date", 'for format do :; done; exec /bin/date "$format"'),
                ("stat", "echo 0"),  # Filesystem without GNU stat birth time.
                ("timeout", 'shift; exec "$@"'),
            ):
                (root / name).write_text(f"#!/bin/sh\n{body}\n")
                (root / name).chmod(0o755)
            env = {**os.environ, "PATH": f"{root}:{os.environ['PATH']}", "LC_ALL": "C",
                   "RTSP_URL": url, "SEGMENT_TIME": "3600"}
            self.process = subprocess.Popen(
                ["/bin/sh", str(script), *args], env=env, start_new_session=True,
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
            )
            try:
                with server.accept()[0] as probe:
                    start_stream(probe, self.frame)
                with server.accept()[0] as recorder:
                    yield recorder
            finally:
                if self.process.poll() is None:
                    os.killpg(self.process.pid, signal.SIGKILL)
                self.process.communicate(timeout=3)

    def finish(self, stalled=False):
        start = time.monotonic()
        output, _ = self.process.communicate(timeout=6)
        elapsed = time.monotonic() - start
        self.assertNotIn("private-fixture", output)
        self.assertIn("RTSP connection successful", output)
        self.assertIn("[REDACTED]", output)
        if stalled:
            self.assertGreaterEqual(elapsed, 0.9, output)
            self.assertIn("timed out", output)
        else:
            self.assertEqual(self.process.returncode, 0, output)
        return output

    def assert_finalized(self, more_than=0):
        path, = self.videos.rglob("*.mp4")
        count = subprocess.check_output([
            "ffprobe", "-v", "error", "-count_packets", "-show_entries",
            "stream=nb_read_packets", "-of", "csv=p=0", str(path),
        ], timeout=5)
        self.assertGreater(int(count), more_than)

    def start_recording(self, recorder):
        start_stream(recorder, self.frame)
        deadline = time.monotonic() + 3
        while not any(self.videos.glob("????/??/??/*.mp4")):
            self.assertLess(time.monotonic(), deadline, "no MP4 opened")
            time.sleep(0.02)

    def test_default_timeout_and_stop(self):
        with self.recording() as recorder:
            self.start_recording(recorder)
            self.process.terminate()
            # Keep sending media until the recorder disconnects, like a live camera.
            for batch in range(1, 21):
                time.sleep(0.05)
                try:
                    recorder.sendall(packets(self.frame, batch * BATCH_SIZE))
                except (BrokenPipeError, ConnectionResetError):
                    break
            self.assertIn("Received signal", self.finish())
            self.assert_finalized()

    def test_stop_while_input_is_stalled(self):
        with self.recording("--timeout", "1") as recorder:
            self.start_recording(recorder)
            # Let FFmpeg drain the initial burst and block on the next TCP read.
            time.sleep(0.4)
            self.assertIsNone(self.process.poll())
            self.process.terminate()
            self.assertIn("Received signal", self.finish())
            self.assert_finalized()

    def test_delay_below_timeout(self):
        with self.recording("--timeout", "2") as recorder:
            start_stream(recorder, self.frame)
            time.sleep(0.6)
            recorder.sendall(packets(self.frame, BATCH_SIZE))
            recorder.shutdown(socket.SHUT_WR)
            self.finish()
            self.assert_finalized(more_than=BATCH_SIZE)

    def test_stalled_recording(self):
        with self.recording("--timeout", "1") as recorder:
            start_stream(recorder, self.frame)
            # FFmpeg can return 0 after a demux timeout once packets were saved.
            self.finish(stalled=True)
            self.assert_finalized()

    def test_stalled_handshake(self):
        with self.recording("--timeout", "1"):
            self.finish(stalled=True)
            self.assertNotEqual(self.process.returncode, 0)


if __name__ == "__main__":
    unittest.main()
