# Run a script in a pretend terminal, and type answers when it asks for them.
#   python3 terminal.py <script and its options> [-- <text> <answer> ...]
# Each answer is typed once its text shows up. "\n" is Enter and "\x03" is Ctrl-C.
# An answer that starts with "hidden:" is typed once the terminal stops showing
# what is typed. It prints all output, and ends with the exit code of the script,
# or with 99 if typing is not visible again at the end.
import fcntl
import os
import pty
import select
import signal
import sys
import termios
import time

args = sys.argv[1:]
split = args.index("--") if "--" in args else len(args)
command = args[:split]
typing = args[split + 1:]
steps = list(zip(typing[::2], typing[1::2]))

main, term = pty.openpty()
pid = os.fork()
if pid == 0:
    os.setsid()
    # Make this the terminal that Ctrl-C and "hang up" go through.
    fcntl.ioctl(term, termios.TIOCSCTTY, 0)
    for fd in (0, 1, 2):
        os.dup2(term, fd)
    if os.fork() == 0:
        # Programs in the background ignore Ctrl-C, and run.sh starts the tests there.
        signal.signal(signal.SIGINT, signal.SIG_DFL)
        os.environ["TERM"] = "xterm"
        os.execvp("dash", ["dash"] + command)
    # Wait here, because the terminal closes when this process ends.
    signal.signal(signal.SIGINT, signal.SIG_IGN)
    code = os.waitstatus_to_exitcode(os.wait()[1])
    if not termios.tcgetattr(0)[3] & termios.ECHO:
        print("typing is still hidden", flush=True)
        code = 99
    os._exit(code & 255)


def typing_is_visible():
    try:
        return bool(termios.tcgetattr(term)[3] & termios.ECHO)
    except termios.error:
        return None  # the script has ended


output, seen, status = b"", 0, None
end = time.time() + 20
while time.time() < end:
    if select.select([main], [], [], 0.1)[0]:
        output += os.read(main, 4096)
    if steps:
        text, answer = steps[0]
        found = output.find(text.encode(), seen)
        hidden = answer.startswith("hidden:")
        if found >= 0 and typing_is_visible() is not hidden:
            seen = found + len(text)
            os.write(main, answer.removeprefix("hidden:").encode().decode("unicode_escape").encode())
            steps.pop(0)
    if status is None:
        done, code = os.waitpid(pid, os.WNOHANG)
        if done:
            status = os.waitstatus_to_exitcode(code)
    elif not select.select([main], [], [], 0)[0]:
        break

print(output.decode().replace("\r\n", "\n"))
if steps or status is None:
    sys.exit(f"not typed: {steps}, exit code: {status}")
sys.exit(status)
