# Run "dns" in a pretend terminal, type the API key, and check that the key is not
# shown and that typing is visible again afterwards.
#   python3 terminal.py <script> <key>
import os
import pty
import select
import sys
import termios
import time

script, key = sys.argv[1], sys.argv[2].encode()
main, term = pty.openpty()
pid = os.fork()
if pid == 0:
    os.setsid()
    for fd in (0, 1, 2):
        os.dup2(term, fd)
    os.execvp("dash", ["dash", script, "dns"])


def typing_is_visible():
    return bool(termios.tcgetattr(term)[3] & termios.ECHO)


output, hidden, status = b"", False, None
end = time.time() + 20
while time.time() < end:
    if select.select([main], [], [], 0.2)[0]:
        output += os.read(main, 4096)
    if not hidden and b"to skip): " in output and not typing_is_visible():
        hidden = True
        os.write(main, key + b"\n")
    if status is None:
        done, code = os.waitpid(pid, os.WNOHANG)
        if done:
            status = code
    elif not select.select([main], [], [], 0)[0]:
        break

print(output.decode())
print(f"hidden={hidden} status={status} visible again={typing_is_visible()}")
sys.exit(not (hidden and status == 0 and typing_is_visible() and key not in output))
