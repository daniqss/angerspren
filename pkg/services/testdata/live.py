"""Tries `services.probe` against real buses and fake peers. For the test VM only: it owns names on the system bus.

    vm -o OUT live.sh probe live.py fake_tray.py fake_player.py
"""
import os, queue, subprocess, sys, threading, time

import dbus

HERE = os.path.dirname(os.path.abspath(__file__))
BUS_PATH = os.path.expanduser("~/session-bus")
os.environ["DBUS_SESSION_BUS_ADDRESS"] = "unix:path=" + BUS_PATH
failures = 0


class Program:
    """A child whose lines can be waited for."""

    def __init__(self, *argv):
        self.name = os.path.basename(argv[1] if argv[0] == sys.executable else argv[0])
        self.child = subprocess.Popen(argv, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1)
        self.lines = queue.Queue()
        threading.Thread(target=self.read, daemon=True).start()

    def read(self):
        for line in self.child.stdout:
            print(f"    {self.name}: {line}", end="", flush=True)
            self.lines.put(line.rstrip())

    def tell(self, line):
        print(f"  > {self.name}: {line}", flush=True)
        self.child.stdin.write(line + "\n")

    def until(self, what, seconds=5):
        """Everything printed up to the line containing `what`; None when it doesn't come."""
        seen, end = [], time.time() + seconds
        while time.time() < end:
            try: line = self.lines.get(timeout=max(0.01, end - time.time()))
            except queue.Empty: break
            seen.append(line)
            if what in line: return seen
        return None

    def stop(self):
        self.child.kill(); self.child.wait()


def check(what, ok):
    global failures
    failures += not ok
    print("ok  " if ok else "FAIL", what, flush=True)


def expect(program, what):
    check(f"{program.name} says {what!r}", program.until(what) is not None)


def show(probe):
    probe.tell("show")
    return "\n".join(probe.until("shown") or [])


def shows(probe, *wanted):
    """The state has every text, soon."""
    for _ in range(20):
        text = show(probe)
        if all(w in text for w in wanted): break
        time.sleep(0.1)
    for w in wanted: check(f"state has {w!r}", w in text)


def session_bus():
    if os.path.exists(BUS_PATH): os.unlink(BUS_PATH)
    child = subprocess.Popen(["dbus-daemon", "--session", "--nofork", "--address=unix:path=" + BUS_PATH])
    while not os.path.exists(BUS_PATH): time.sleep(0.05)
    return child


def script(name, *args): return Program(sys.executable, os.path.join(HERE, name), *args)


def notify(*args): return subprocess.Popen(["notify-send", *args], stdout=subprocess.PIPE, text=True)


bus = session_bus()
probe = Program(os.path.join(HERE, "probe"), str(os.getuid()))
time.sleep(1)

print("== notifications")
one = notify("-p", "-a", "tester", "-u", "critical", "-t", "1500", "Hello", "a body")
expect(probe, "NotificationAdded { id: 1 }")
shows(probe, "note 1 app=tester summary=Hello body=a body urgency=Urgency.Critical ms=1500 actions=0 image=none")
check("notify-send got the id", one.communicate(timeout=5)[0].strip() == "1")
notify("-r", "1", "Hello again").wait(5)
expect(probe, "NotificationReplaced { id: 1 }")
shows(probe, "note 1 app=notify-send summary=Hello again")
acted = notify("-A", "yes=Yes", "-A", "no=No", "Question")
expect(probe, "NotificationAdded { id: 2 }")
shows(probe, "actions=2")
probe.tell("invoke 2 no")
expect(probe, "NotificationClosed { id: 2 }")
check("notify-send got the action", acted.communicate(timeout=5)[0].strip() == "no")
waiting = notify("-w", "Wait for me")
expect(probe, "NotificationAdded { id: 3 }")
probe.tell("dismiss 3")
check("a waiting notify-send ends when dismissed", waiting.wait(5) == 0)
session = dbus.SessionBus()
server = session.get_object("org.freedesktop.Notifications", "/org/freedesktop/Notifications")
raw = dbus.Struct((2, 1, 8, True, 8, 4, dbus.ByteArray(bytes(range(8)))), signature="iiibiiay")
# an empty list only gets through when introspection told dbus-python its type
server.Notify("py", 0, "", "Picture", "", [], {"image-data": raw}, -1, dbus_interface="org.freedesktop.Notifications")
shows(probe, "summary=Picture body= urgency=Urgency.Normal ms=5000 actions=0 image=2x1")

print("== tray")
tray = script("fake_tray.py")
expect(tray, "registered")
expect(probe, "TrayChanged")
sender = next((l.split()[1] for l in show(probe).splitlines() if l.startswith("item")), "")
shows(probe, "/org/ayatana/fake id=fake title=Fake app status=ItemStatus.Active icon=app-one sizes=1 menu=true only_menu=false")
named = script("fake_tray.py", "org.kde.StatusNotifierItem-99-1")
expect(named, "registered")
shows(probe, "item org.kde.StatusNotifierItem-99-1/StatusNotifierItem id=fake")
tray.tell("icon app-two")
shows(probe, "icon=app-two")
probe.tell("activate " + sender); expect(tray, "Activate 1 2")
probe.tell("scroll " + sender); expect(tray, "Scroll 120 vertical")
probe.tell("menu " + sender)
expect(probe, "MenuChanged")
shows(probe, "entry 1 label=Show window enabled=true", "separator=true", "entry 3 label=Mute enabled=false visible=true separator=false Toggle.Check checked=true", "  entry 5 label=Deep")
tray.tell("rename Renamed"); shows(probe, "entry 5 label=Renamed")
tray.tell("grow"); shows(probe, "entry 6 label=Added later")
probe.tell("click 1"); expect(tray, "Event 1 clicked")
probe.tell("close"); expect(tray, "Event 0 closed")
named.stop(); tray.stop()
time.sleep(0.5)
check("items vanish with their apps", "item " not in show(probe))

print("== player")
player = script("fake_player.py")
expect(player, "ready")
expect(probe, "TrackChanged")
shows(probe, "player org.mpris.MediaPlayer2.spotify title=First artist=One, Two album=Album art=https://art/First Playback.Playing next=true previous=false")
player.tell("track Second"); expect(probe, "TrackChanged")
shows(probe, "title=Second")
probe.tell("next"); expect(player, "Next")
probe.tell("toggle"); expect(player, "Pause")
player.tell("status Paused"); shows(probe, "Playback.Paused")
probe.tell("toggle"); expect(player, "Play")

print("== the session bus restarts")
bus.kill(); bus.wait()
expect(probe, "session bus lost")
player.stop()
bus = session_bus()
player = script("fake_player.py")
expect(player, "ready")
expect(probe, "session bus back")
shows(probe, "title=First", "summary=Picture")
notify("After the restart").wait(5)
shows(probe, "summary=After the restart")

print("== system services appear after us")
MOCK = "org.freedesktop.DBus.Mock"
system = dbus.SystemBus()


def mock(template, name):
    child = subprocess.Popen([sys.executable, "-m", "dbusmock", "--system", "--template", template], stdout=subprocess.DEVNULL)
    while not system.name_has_owner(name): time.sleep(0.1)
    return child


def at(name, path): return system.get_object(name, path, introspect=False)


UP, NM, BZ = "org.freedesktop.UPower", "org.freedesktop.NetworkManager", "org.bluez"
shows(probe, "network wifi=false signal_wifi_statusbar_not_connected label= ethernet=false", "bluetooth bluetooth_disabled bluetooth is unavailable")
upower = mock("upower", UP)
up = dbus.Interface(at(UP, "/org/freedesktop/UPower"), MOCK)
up.AddDischargingBattery("bat0", "X1", 21.0, dbus.Int64(5400))
up.AddAC("ac", "Charger")
shows(probe, "battery Laptop battery_full level=21 1h 30m left")
display = dbus.Interface(at(UP, "/org/freedesktop/UPower/devices/DisplayDevice"), MOCK)
display.AddProperty("org.freedesktop.UPower.Device", "PowerSupply", True)
# dbus-python guesses a dict's type from its first value
display.UpdateProperties("org.freedesktop.UPower.Device", dbus.Dictionary({
    "PowerSupply": True, "Type": dbus.UInt32(2), "State": dbus.UInt32(2), "IsPresent": True, "Percentage": 21.0}, signature="sv"))
shows(probe, "display laptop=true level=21 battery_0_bar discharging")
display.UpdateProperties("org.freedesktop.UPower.Device", {"Percentage": 20.0})
expect(probe, "BatteryLow")
shows(probe, "summary=Battery Low body=Battery level is at 20%")
upower.kill(); upower.wait()
time.sleep(0.5)
check("batteries go with UPower", "battery " not in show(probe).replace("Battery", ""))

nm = mock("networkmanager", NM)
root = dbus.Interface(at(NM, "/org/freedesktop/NetworkManager"), MOCK)
wlan = root.AddWiFiDevice("wlan0", "wlan0", dbus.UInt32(100), dbus_interface=MOCK)
eth = root.AddEthernetDevice("eth0", "eth0", dbus.Int32(30), dbus_interface=MOCK)
ap = root.AddAccessPoint(wlan, "ap0", "test net", "00:00:00:00:00:00", dbus.UInt32(2), dbus.UInt32(2412), dbus.UInt32(54), dbus.Byte(60), dbus.UInt32(0x188))
radio = dbus.Interface(at(NM, wlan), MOCK)
radio.AddProperty(NM + ".Device.Wireless", "ActiveAccessPoint", dbus.ObjectPath("/"))
radio.UpdateProperties(NM + ".Device.Wireless", {"ActiveAccessPoint": ap})
shows(probe, "network wifi=true network_wifi_3_bar label=test net ethernet=false")
dbus.Interface(at(NM, ap), MOCK).UpdateProperties(NM + ".AccessPoint", {"Strength": dbus.Byte(90)})
shows(probe, "signal_wifi_4_bar")
dbus.Interface(at(NM, eth), MOCK).UpdateProperties(NM + ".Device", {"State": dbus.UInt32(100)})
shows(probe, "lan label=Wired ethernet=true")
probe.tell("wifi")
shows(probe, "network wifi=false")

bluez = mock("bluez5", BZ)
tooth = dbus.Interface(at(BZ, "/"), "org.bluez.Mock")
tooth.AddAdapter("hci0", "box")
phone = tooth.AddDevice("hci0", "00:00:00:00:00:01", "Test phone")
shows(probe, "bluetooth bluetooth 0 connected", "device Test phone 00:00:00:00:00:01 smartphone battery=Option.None")
probe.tell("device " + phone)
shows(probe, "device Test phone Paired")
manager = system.get_object(BZ, phone).GetAll("org.bluez.Device1", dbus_interface="org.freedesktop.DBus.Properties")
check("the device is trusted", manager["Trusted"] == True)
probe.tell("device " + phone); shows(probe, "device Test phone Connected", "bluetooth bluetooth_connected 1 connected")
probe.tell("device " + phone); shows(probe, "device Test phone Paired")
# the mock can't scan without a filter
at(BZ, "/org/bluez/hci0").SetDiscoveryFilter(dbus.Dictionary({}, signature="sv"), dbus_interface="org.bluez.Adapter1")
probe.tell("scan"); shows(probe, "scanning for devices")
probe.tell("scan"); shows(probe, "0 connected")
probe.tell("power"); shows(probe, "bluetooth bluetooth_disabled off")
probe.tell("power"); shows(probe, "0 connected")
probe.tell("forget " + phone)
time.sleep(0.5)
check("the device is forgotten", "device " not in show(probe))
bluez.kill(); bluez.wait()
shows(probe, "bluetooth is unavailable")
bluez = mock("bluez5", BZ)
dbus.Interface(at(BZ, "/"), "org.bluez.Mock").AddAdapter("hci0", "box")
shows(probe, "bluetooth bluetooth 0 connected")

print("== idle")
probe.tell("close")
time.sleep(1)
def ticks(): return sum(map(int, open(f"/proc/{probe.child.pid}/stat").read().rsplit(")", 1)[1].split()[11:13]))
before = ticks(); time.sleep(3)
check("an idle probe uses no processor time", ticks() == before)
check("the probe never died", probe.child.poll() is None)

for child in [player, probe]: child.stop()
for child in [bluez, nm, bus]: child.kill()
print("failures:", failures)
sys.exit(failures > 0)
