"""Keep the Duo docking motion alongside the synthetic UI test screenshots.

Only invoked by the Duo simulator job. Pass the test log through unchanged.
An unavailable video encoder must not turn a passing UI test into a failure.
"""

import signal
import subprocess
import sys


def capture(device, path):
    recorder = None
    try:
        for line in sys.stdin.buffer:
            sys.stdout.buffer.write(line)
            sys.stdout.buffer.flush()
            if recorder is None and line.strip() == b"Duo recording begin":
                try:
                    recorder = subprocess.Popen(
                        ["xcrun", "simctl", "io", device, "recordVideo",
                         "--display=primary-1", "--mask=ignored", "--codec=h264", path],
                        stdin=subprocess.DEVNULL,
                        stdout=subprocess.DEVNULL,
                    )
                except OSError as error:
                    print(f"Simulator video unavailable: {error}", file=sys.stderr)
            # XCTest can end a failing case before it prints the final marker.
            # Don't record later cases or a screen that has already refolded.
            if recorder is not None and (line.strip() == b"Duo recording end" or
                                         line.startswith(b"Test Case '")):
                stop(recorder)
                recorder = None
    finally:
        if recorder is not None:
            stop(recorder)


def stop(recorder):
    recorder.send_signal(signal.SIGINT)
    try:
        recorder.wait(timeout=10)
    except subprocess.TimeoutExpired:
        recorder.kill()
        recorder.wait()


if __name__ == "__main__":
    capture(*sys.argv[1:])
