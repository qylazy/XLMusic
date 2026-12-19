"""Exercise the production receiver against inherited pipes, without AppKit."""
import json
from pathlib import Path
import subprocess
import tempfile
import unittest

SDK = Path(__file__).resolve().parents[1]
LIMIT = 4 * 1024 * 1024


def frame(seq, kind, **fields):
    return json.dumps(dict(v=1, seq=seq, type=kind, **fields)).encode() + b"\n"


def snapshot(seq, **changes):
    fields = dict(title="一", artist="歌手", playing=True, durationMs=2000, positionMs=100,
                  lines=[dict(startMs=100, endMs=800, text="一\n二", translation="First",
                              words=[dict(startMs=110, endMs=200, text="一")])])
    fields.update(changes)
    return frame(seq, "snapshot", **fields)


class ReceiverTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temporary = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temporary.cleanup)
        cls.helper = Path(temporary.name) / "receiver"
        subprocess.run(["xcrun", "swiftc", "-parse-as-library", "-O", SDK / "Receiver.swift",
                        SDK / "tests" / "ReceiverHarness.swift", "-o", cls.helper], check=True)

    def run_helper(self, data):
        return subprocess.run([self.helper, "--inspect"], input=data, capture_output=True, timeout=10)

    def test_state_changes_and_eof(self):
        result = self.run_helper(frame(0, "hello") + snapshot(1)
                                 + frame(2, "clock", positionMs=380, playing=False)
                                 + frame(3, "clock", positionMs=35, playing=False)
                                 + snapshot(4, title="二", lines=[], positionMs=0)
                                 + frame(5, "clear"))
        self.assertEqual(result.returncode, 0, result.stderr)
        replies = [json.loads(row) for row in result.stdout.splitlines()]
        self.assertEqual(replies, [
            dict(v=1, seq=i, type="ready" if i == 0 else "ack") for i in range(6)
        ])
        self.assertEqual([json.loads(row) for row in result.stderr.splitlines()], [
            ["snapshot", "一", "歌手", True, 100, 2000, "First", 200],
            ["clock", 380, False],
            ["clock", 35, False],
            ["snapshot", "二", "歌手", True, 0, 2000, None, None],
            ["clear"],
        ])

    def test_invalid_frames(self):
        hello = frame(0, "hello")
        for tail in (
            frame(0, "clear"),
            frame(2, "clear"),
            frame(1, "hello"),
            frame(1, "clock", positionMs=7, playing=True),
            snapshot(1, positionMs=-1),
            snapshot(1, lines=[dict(startMs=10, endMs=9, text="bad", words=[])]),
            snapshot(1, lines=[dict(startMs=10, endMs=50, text="bad",
                                    words=[dict(startMs=9, endMs=30, text="bad")])]),
            b"\xff\n",
            '{"v":1,"seq":1,"type":"clear"}'.encode("utf-16") + b"\n",
            b"\n",
            b"{}",
            b" " * (LIMIT + 1),
        ):
            with self.subTest(tail=tail[:72]):
                result = self.run_helper(hello + tail)
                self.assertEqual(result.returncode, 2)
                self.assertEqual(result.stdout, b'{"v":1,"seq":0,"type":"ready"}\n')
                self.assertEqual(result.stderr, b"")
        self.assertEqual(self.run_helper(b'{"v":2,"seq":0,"type":"hello"}\n').stdout, b"")

    def test_idle_timeout_and_fragmented_input(self):
        with subprocess.Popen([self.helper], stdin=subprocess.PIPE, stdout=subprocess.PIPE) as child:
            child.stdin.write(b'{"v"')
            child.stdin.flush()
            child.stdin.write(b':1,"seq":0,"type":"hello"}\n')
            child.stdin.flush()
            self.assertEqual(child.wait(timeout=8), 2)
            self.assertEqual(child.stdout.read(), b'{"v":1,"seq":0,"type":"ready"}\n')

    def test_monotonic_interpolation(self):
        subprocess.run([self.helper, "--clock-test"], timeout=5, check=True)


if __name__ == "__main__":
    unittest.main()
