"""Records a Hyprland session for `hyprland.probe`: a snapshot, then for each thing done the events
it caused and the snapshot after it. Only for the test VM, because it opens and moves windows.

usage: python3 probe.py DIR [SEED]"""
import os, random, socket, subprocess, sys, time

out = sys.argv[1]
sockets = f"{os.environ['XDG_RUNTIME_DIR']}/hypr/{os.environ['HYPRLAND_INSTANCE_SIGNATURE']}"


def request(text):
    s = socket.socket(socket.AF_UNIX)
    s.connect(f"{sockets}/.socket.sock")
    s.sendall(text.encode())
    reply = b""
    while chunk := s.recv(65536):
        reply += chunk
    return reply


events = socket.socket(socket.AF_UNIX)
events.connect(f"{sockets}/.socket2.sock")
events.settimeout(0.3)


def drain():
    got = b""
    try:
        while chunk := events.recv(65536):
            got += chunk
    except socket.timeout:
        return got


step = 0


def record(what):
    global step
    for name, data in (("events", drain()), ("snapshot", request("[[BATCH]]j/monitors;j/workspaces;j/clients")), ("what", what.encode())):
        with open(f"{out}/{step}.{name}", "wb") as f:
            f.write(data)
    step += 1


def do(lua):
    reply = request(f"dispatch hl.dsp.{lua}").decode()
    record(lua if reply == "ok" else f"{lua}: {reply}")


def foot(app, *args):
    subprocess.Popen(["foot", "-a", app, *args], stderr=subprocess.DEVNULL)
    time.sleep(1.5)
    record(f"foot {app}")


subprocess.run(["hyprctl", "output", "create", "headless", "TWO"], stdout=subprocess.DEVNULL)
time.sleep(1)
drain()
record("start")
one, two = [line.split()[1] for line in request("monitors").decode().splitlines() if line.startswith("Monitor")]
sleep = ["sh", "-c", "sleep 600"]

foot("one", "-T", "a, b", *sleep)
do("focus({workspace = '3', on_current_monitor = true})")
foot("two", *sleep)
# the title changes while it runs, and it closes by itself
foot("three", "sh", "-c", r"printf '\033]0;new, title\007'; sleep 2")
time.sleep(2)
record("three closed itself")
do("window.move({workspace = '5', follow = false})")
do("focus({workspace = '5'})")
do(f"focus({{monitor = '{two}'}})")
do("focus({workspace = '5', on_current_monitor = true})")
foot("four", *sleep)
do("workspace.toggle_special('magic')")
foot("five", *sleep)
do("workspace.toggle_special('magic')")
do(f"workspace.swap_monitors({{monitor1 = '{one}', monitor2 = '{two}'}})")
do("workspace.rename({workspace = '5', name = 'mail, web'})")
do(f"workspace.move({{workspace = '5', monitor = '{one}'}})")
do("workspace.change_id({workspace = '5', id = 8})")

# what `focus_workspace` sends for another monitor
reply = request(f"[[BATCH]]dispatch hl.dsp.focus({{monitor = '{two}'}});dispatch hl.dsp.focus({{workspace = '2', on_current_monitor = true}})")
assert reply == b"ok\n\n\nok", reply
record("focus_workspace")

random.seed(int(sys.argv[2]) if len(sys.argv) > 2 else 1)
for _ in range(60):
    n, monitor = random.randint(1, 9), random.choice([one, two])
    do(random.choice([
        f"focus({{workspace = '{n}', on_current_monitor = true}})",
        f"focus({{workspace = '{n}'}})",
        f"focus({{monitor = '{monitor}'}})",
        f"window.move({{workspace = '{n}', follow = false}})",
        f"window.move({{workspace = '{n}'}})",
        f"workspace.move({{workspace = '{n}', monitor = '{monitor}'}})",
        "workspace.toggle_special('magic')",
    ]))

subprocess.run(["hyprctl", "output", "remove", "TWO"], stdout=subprocess.DEVNULL)
time.sleep(1)
record("output removed")
do("window.close()")
request("reload")
time.sleep(1)
record("reload")
