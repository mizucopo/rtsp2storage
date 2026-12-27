"""Control the entrypoint clock and timer without changing the system date."""

import os
from pathlib import Path
import signal
import subprocess
import sys
from tempfile import TemporaryDirectory
import time
import unittest


ENTRYPOINT = Path(__file__).resolve().parents[2] / "src" / "entrypoint.sh"


class DirectoryTest(unittest.TestCase):
    def setUp(self):
        temporary = TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.videos = self.root / "videos"
        self.videos.mkdir()
        self.original = self.videos / "existing.mp4"
        self.original.write_bytes(b"existing")
        self.script = self.root / "entrypoint.sh"
        self.script.write_text(ENTRYPOINT.read_text().replace("/videos", str(self.videos)))
        self.clock = self.root / "today"
        self.clock.write_text("2028/02/28")
        commands = {
            "date": f"#!{sys.executable}\n" + '''
from datetime import datetime, timedelta
from pathlib import Path
import sys
if sys.argv[1:] == ["+%Y/%m/%d"]:
    print(Path("today").read_text())
elif sys.argv[1] == "-d" and not Path("fail_tomorrow").exists():
    today = datetime.strptime(sys.argv[2], "%Y/%m/%d +1 day")
    print((today + timedelta(days=1)).strftime("%Y/%m/%d"))
else:
    sys.exit(1)
''',
            "sleep": """#!/bin/sh
if [ "$1" = 0.2 ]; then exec /bin/sleep "$1"; fi
[ "$1" -le 3600 ] || exit 1
while [ ! -f tick ]; do /bin/sleep 0.02; done
rm tick
""",
            "timeout": "#!/bin/sh\nexit 0\n",
            "ffmpeg": f"#!{sys.executable}\n" + '''
from pathlib import Path
import signal
import sys
def stop(*args):
    Path("finalized").touch()
    sys.exit(0)
signal.signal(signal.SIGTERM, stop)
Path("started").touch()
signal.pause()
''',
        }
        for name, source in commands.items():
            path = self.root / name
            path.write_text(source)
            path.chmod(0o755)

    def start(self):
        env = {**os.environ, "PATH": f"{self.root}:{os.defpath}",
               "RTSP_URL": "rtsp://camera.invalid/live", "SEGMENT_TIME": "4"}
        self.process = subprocess.Popen(
            ["/bin/sh", str(self.script)], cwd=self.root, env=env,
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, start_new_session=True,
        )
        self.addCleanup(self.stop)

    def stop(self):
        if self.process.poll() is None:
            os.killpg(self.process.pid, signal.SIGKILL)
            self.process.communicate(timeout=3)

    def wait_for(self, path):
        deadline = time.monotonic() + 5
        while not path.exists():
            if self.process.poll() is not None:
                self.fail(self.process.communicate()[0])
            self.assertLess(time.monotonic(), deadline, str(path))
            time.sleep(0.02)

    def advance(self, date):
        self.clock.write_text(date)
        (self.root / "tick").touch()

    def test_rolling_window_crosses_leap_day_and_outlives_730_days(self):
        self.start()
        self.wait_for(self.root / "started")
        self.assertTrue((self.videos / "2028/02/28").is_dir())
        self.assertTrue((self.videos / "2028/02/29").is_dir())
        self.assertFalse((self.videos / "2028/03/01").exists())
        for today, tomorrow in (("2028/02/29", "2028/03/01"),
                                ("2030/12/31", "2031/01/01"), ("2031/01/01", "2031/01/02")):
            self.advance(today)
            self.wait_for(self.videos / tomorrow)
            self.assertTrue((self.videos / today).is_dir())
        self.process.terminate()
        output, _ = self.process.communicate(timeout=3)
        self.assertEqual(self.process.returncode, 0, output)
        self.assertTrue((self.root / "finalized").exists())
        self.assertEqual(self.original.read_bytes(), b"existing")

    def assert_failure(self, diagnostic, *, started=False):
        output, _ = self.process.communicate(timeout=5)
        self.assertNotEqual(self.process.returncode, 0, output)
        self.assertIn("ERROR", output)
        self.assertIn(diagnostic, output)
        self.assertEqual((self.root / "started").exists(), started)
        self.assertEqual((self.root / "finalized").exists(), started)
        self.assertEqual(self.original.read_bytes(), b"existing")

    def test_date_calculation_failure(self):
        (self.root / "fail_tomorrow").touch()
        self.start()
        self.assert_failure("date")

    def test_startup_directory_failure(self):
        (self.videos / "2028").touch()
        self.start()
        self.assert_failure("2028/02/28")

    def test_existing_directory_rejects_new_files(self):
        (self.videos / "2028/02/28").mkdir(parents=True)
        mktemp = self.root / "mktemp"
        mktemp.write_text("#!/bin/sh\nexit 1\n")
        mktemp.chmod(0o755)
        self.start()
        self.assert_failure("Cannot write to recording directory")

    def test_refresh_failure_waits_for_finalization_and_overrides_success(self):
        self.start()
        self.wait_for(self.root / "started")
        (self.videos / "2028/03").touch()
        self.advance("2028/02/29")
        self.assert_failure("2028/03/01", started=True)

    def test_invalid_clock_output_during_recording(self):
        self.start()
        self.wait_for(self.root / "started")
        self.advance("")
        self.assert_failure("date", started=True)


if __name__ == "__main__":
    unittest.main()
