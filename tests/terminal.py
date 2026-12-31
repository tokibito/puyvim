"""Runs the built puyvim in a real (pseudo) terminal: python3 tests/terminal.py [PROGRAM]

Needs only the standard library, on Windows also `pip install pywinpty`. What the screen shows is tested in packages/core; here it is
about what only the system can tell: the modes of the terminal, signals, pipes and other programs.
"""

import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time

WINDOWS = os.name == "nt"
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WORK = os.path.realpath(tempfile.mkdtemp(prefix="puyvim-test-"))
ENV = dict(os.environ, TERM="xterm-256color", HOME=WORK, USERPROFILE=WORK, APPDATA=WORK, LOCALAPPDATA=WORK)
for name in ("XDG_CONFIG_HOME", "XDG_STATE_HOME", "COLORTERM", "SHELL"):
    ENV.pop(name, None)


def default_program():
    machine = os.uname().machine.lower() if not WINDOWS else os.environ["PROCESSOR_ARCHITECTURE"].lower()
    cpu = "arm64" if machine in ("arm64", "aarch64") else "x64"
    system = {"win32": "windows", "darwin": "macos"}.get(sys.platform, "linux")
    return os.path.join(ROOT, "dist", f"{system}-{cpu}", "puyvim.exe" if WINDOWS else "puyvim")


PROGRAM = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else default_program()


class Terminal:
    """A program in a terminal of 80x24"""

    def __init__(self, *args):
        self.output = ""
        if WINDOWS:
            import threading
            import winpty

            self.pty = winpty.PtyProcess.spawn(list(args), cwd=WORK, env=ENV, dimensions=(24, 80))

            def read():
                try:
                    while True:
                        self.output += self.pty.read(4096)
                except (EOFError, OSError):
                    pass

            threading.Thread(target=read, daemon=True).start()
        else:
            import fcntl
            import pty
            import struct
            import termios

            self.pid, self.fd = pty.fork()
            if self.pid == 0:
                os.chdir(WORK)
                fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 80, 0, 0))
                os.execve(args[0], args, ENV)
        self.status = None

    def pump(self, seconds):
        if WINDOWS:
            time.sleep(seconds)
            return
        import select

        if self.status is None and select.select([self.fd], [], [], seconds)[0]:
            try:
                self.output += os.read(self.fd, 65536).decode("utf-8", "replace")
            except OSError:
                time.sleep(seconds)

    def until(self, condition, what, seconds=10):
        end = time.time() + seconds
        while not condition():
            if time.time() > end:
                raise AssertionError(f"{what}; the end of the output: {self.output[-1500:]!r}")
            self.pump(0.02)

    def expect(self, text):
        """Waits for a text after what the last call found"""
        plain = lambda: re.sub(r"\x1b(\[[0-9;?<>=]*[ -/]*[@-~]|\][^\x07\x1b]*(\x07|\x1b\\))", "", self.output)
        self.until(lambda: text in plain(), f"no {text!r}")
        self.output = ""

    def send(self, keys, pause=0.2):
        if WINDOWS:
            self.pty.write(keys)
        else:
            os.write(self.fd, keys.encode())
        end = time.time() + pause
        while time.time() < end:
            self.pump(0.02)

    def has_ended(self):
        if WINDOWS:
            if not self.pty.isalive():
                self.status = self.pty.exitstatus
        elif self.status is None:
            pid, status = os.waitpid(self.pid, os.WNOHANG)
            if pid:
                self.status = os.WEXITSTATUS(status) if os.WIFEXITED(status) else -os.WTERMSIG(status)
        return self.status is not None

    def expect_end(self, status=0):
        self.until(self.has_ended, "it does not end")
        assert self.status == status, f"exit code {self.status} instead of {status}: {self.output[-1500:]!r}"

    def kill(self):
        if WINDOWS:
            subprocess.run(["taskkill", "/F", "/T", "/PID", str(self.pty.pid)], capture_output=True)
        else:
            os.kill(self.pid, signal.SIGKILL)
        self.until(self.has_ended, "it cannot be killed")


def path(name):
    return os.path.join(WORK, name)


def write(name, text):
    with open(path(name), "w", encoding="utf-8", newline="") as file:
        file.write(text)


def check(name, expected):
    with open(path(name), encoding="utf-8", newline="") as file:
        text = file.read()
    assert text == expected, f"{name} has {text!r} instead of {expected!r}"


def edits_and_saves():
    write("a.txt", "one\ntwo\n")
    vim = Terminal(PROGRAM, "a.txt")
    vim.expect("two")
    vim.send("A 日本語\x1b")
    vim.send("jdd")
    vim.send(":wq\r")
    vim.expect_end()
    check("a.txt", "one 日本語\n")


def reads_the_standard_input():
    write("b.txt", "piped\n")
    if WINDOWS:
        vim = Terminal(os.environ["COMSPEC"], "/d", "/c", f"type b.txt | {PROGRAM} -")
    else:
        vim = Terminal("/bin/sh", "-c", f"cat b.txt | '{PROGRAM}' -")
    vim.expect("piped")
    vim.send("x:w c.txt\r")
    vim.until(lambda: os.path.exists(path("c.txt")), "nothing was written")
    vim.send(":q!\r")
    vim.expect_end()
    check("c.txt", "iped\n")


def runs_other_programs():
    write("d.txt", "text\n")
    vim = Terminal(PROGRAM, "d.txt")
    vim.expect("text")
    vim.send(":!echo made> e.txt\r")
    vim.expect("Press ENTER")
    vim.send("\r")
    vim.send("x:wq\r")
    vim.expect_end()
    check("d.txt", "ext\n")
    assert os.path.exists(path("e.txt"))


def can_be_interrupted():
    write("f.txt", "text\n")
    vim = Terminal(PROGRAM, "f.txt")
    vim.expect("text")
    vim.send("qqq")
    vim.send("qq@qq")
    vim.send("@q", 0.5)
    vim.send("\x03", 0.5)
    vim.send("x:wq\r")
    vim.expect_end()
    check("f.txt", "ext\n")


def recovers_after_a_crash():
    write("g.txt", "old\n")
    vim = Terminal(PROGRAM, "g.txt")
    vim.expect("old")
    # The swap file comes when the keys rest for a while
    vim.send("ccnew\x1b", 3)
    vim.kill()
    check("g.txt", "old\n")
    vim = Terminal(PROGRAM, "g.txt")
    vim.expect("(R)ecover")
    vim.send("r", 0.5)
    vim.send(":wq\r")
    vim.expect_end()
    check("g.txt", "new\n")


def restores_the_terminal():
    import termios

    write("h.txt", "text\n")
    for how in ("quit", "signal"):
        vim = Terminal("/bin/sh", "-c", f"'{PROGRAM}' h.txt; echo done; read x")
        before = termios.tcgetattr(vim.fd)
        vim.expect("text")
        vim.until(lambda: not termios.tcgetattr(vim.fd)[3] & termios.ICANON, "no raw mode")
        if how == "quit":
            vim.send(":q\r")
        else:
            found = subprocess.run(["pgrep", "-P", str(vim.pid)], capture_output=True, text=True, check=True)
            os.kill(int(found.stdout), signal.SIGTERM)
        vim.until(lambda: "done" in vim.output, "it does not end")
        assert "\x1b[?1049l" in vim.output, "the first screen is not back"
        assert termios.tcgetattr(vim.fd)[3] == before[3], f"the mode of the terminal is not back after {how}"
        vim.send("\r")
        vim.expect_end()


def stops_and_goes_on():
    write("i.txt", "text\n")
    shell = Terminal("/bin/bash", "--norc", "-i")
    shell.send("PS1='ready '; echo\r")
    shell.send(f"'{PROGRAM}' i.txt\r")
    shell.expect("text")
    shell.send("x", 0.5)
    shell.send("\x1a")
    shell.expect("ready")
    shell.send("fg\r", 1)
    shell.send("x:wq\r", 0.5)
    shell.send("exit\r")
    shell.expect_end()
    check("i.txt", "xt\n")


tests = [edits_and_saves, reads_the_standard_input, runs_other_programs, can_be_interrupted, recovers_after_a_crash]
if not WINDOWS:
    tests += [restores_the_terminal, stops_and_goes_on]
failures = 0
for test in tests:
    try:
        test()
        print("ok    ", test.__name__, flush=True)
    except AssertionError as error:
        failures += 1
        print("FAILED", test.__name__, error, sep="\n  ", flush=True)
shutil.rmtree(WORK, ignore_errors=True)
sys.exit(failures > 0)
