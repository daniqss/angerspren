"""BlueZ and UPower for the menu's pages, on the test VM's system bus.

Commands come as lines from the FIFO `system.ctl`, and every call that changes something is a line in `system.log`:
    batteries N      this many more mice, for the list to scroll
    bluez off|on     BlueZ leaves or comes back
"""
import os
import dbus, dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib

DBusGMainLoop(set_as_default=True)
bus = dbus.SystemBus()
PROPS, OBJECTS = "org.freedesktop.DBus.Properties", "org.freedesktop.DBus.ObjectManager"
ADAPTER, DEVICE, BATTERY, MANAGER = "org.bluez.Adapter1", "org.bluez.Device1", "org.bluez.Battery1", "org.bluez.AgentManager1"
UPOWER, POWER = "org.freedesktop.UPower", "org.freedesktop.UPower.Device"
HCI = "/org/bluez/hci0"
log = open("system.log", "w", buffering=1)
objects = {}


def said(*words): print(*words, file=log)


class Thing(dbus.service.Object):
    """An object with properties on any interface."""

    def __init__(self, path, props):
        super().__init__(bus, path)
        self.path, self.props = path, props
        objects[path] = self

    def has(self, iface): return iface in self.props

    def change(self, iface, **values):
        self.props[iface].update(values)
        self.PropertiesChanged(iface, dbus.Dictionary(values, signature="sv"), [])

    def ifaces(self):
        return dbus.Dictionary({i: dbus.Dictionary(p, signature="sv") for i, p in self.props.items()}, signature="sa{sv}")

    @dbus.service.method(PROPS, in_signature="s", out_signature="a{sv}")
    def GetAll(self, iface): return dbus.Dictionary(self.props.get(iface, {}), signature="sv")

    @dbus.service.method(PROPS, in_signature="ss", out_signature="v")
    def Get(self, iface, name): return self.props[iface][name]

    @dbus.service.method(PROPS, in_signature="ssv")
    def Set(self, iface, name, value):
        said("set", self.path, name, value)
        self.change(iface, **{name: value})

    @dbus.service.signal(PROPS, signature="sa{sv}as")
    def PropertiesChanged(self, iface, changed, invalidated): pass


class Root(dbus.service.Object):
    @dbus.service.method(OBJECTS, out_signature="a{oa{sa{sv}}}")
    def GetManagedObjects(self): return {p: o.ifaces() for p, o in objects.items() if p.startswith("/org/bluez")}

    @dbus.service.signal(OBJECTS, signature="oa{sa{sv}}")
    def InterfacesAdded(self, path, ifaces): pass

    @dbus.service.signal(OBJECTS, signature="oas")
    def InterfacesRemoved(self, path, ifaces): pass


class Adapter(Thing):
    @dbus.service.method(ADAPTER)
    def StartDiscovery(self):
        said("scan on")
        self.change(ADAPTER, Discovering=True)
        GLib.timeout_add(1500, lambda: device(20, "Aaa found", "audio-card", scan=True) and False)

    @dbus.service.method(ADAPTER)
    def StopDiscovery(self):
        said("scan off")
        self.change(ADAPTER, Discovering=False)

    @dbus.service.method(ADAPTER, in_signature="o")
    def RemoveDevice(self, path):
        said("forget", path)
        gone = objects.pop(str(path))
        gone.remove_from_connection()
        root.InterfacesRemoved(path, list(gone.props))


class Device(Thing):
    def later(self, done, **values):
        """Radios take their time."""
        GLib.timeout_add(1500, lambda: (self.change(DEVICE, **values), done()) and False)

    @dbus.service.method(DEVICE, async_callbacks=("done", "failed"))
    def Connect(self, done, failed): said("connect", self.path); self.later(done, Connected=True)

    @dbus.service.method(DEVICE, async_callbacks=("done", "failed"))
    def Disconnect(self, done, failed): said("disconnect", self.path); self.later(done, Connected=False)

    @dbus.service.method(DEVICE, async_callbacks=("done", "failed"))
    def Pair(self, done, failed): said("pair", self.path); self.later(done, Paired=True)


class Manager(Thing):
    @dbus.service.method(MANAGER, in_signature="os")
    def RegisterAgent(self, path, how): said("agent", how)

    @dbus.service.method(MANAGER, in_signature="o")
    def RequestDefaultAgent(self, path): pass


class Upower(Thing):
    @dbus.service.method(UPOWER, out_signature="ao")
    def EnumerateDevices(self): return [p for p, o in objects.items() if o.has(POWER) and not p.endswith("DisplayDevice")]

    @dbus.service.method(UPOWER, out_signature="o")
    def GetDisplayDevice(self): return "/org/freedesktop/UPower/devices/DisplayDevice"

    @dbus.service.signal(UPOWER, signature="o")
    def DeviceAdded(self, path): pass


def device(n, name, icon, paired=False, connected=False, battery=None, scan=False):
    path = f"{HCI}/dev_00_00_00_00_00_{n:02}"
    if path in objects: return True
    address = f"00:00:00:00:00:{n:02}"
    ifaces = {DEVICE: {
        "Adapter": dbus.ObjectPath(HCI), "Address": address, "AddressType": "public", "Alias": name or address.replace(":", "-"), "Blocked": False,
        "Connected": connected, "Paired": paired, "Bonded": paired, "Trusted": paired, "LegacyPairing": False, "UUIDs": dbus.Array([], signature="s"),
        **({"Name": name} if name else {}), **({"Icon": icon} if icon else {})}}
    if battery is not None: ifaces[BATTERY] = {"Percentage": dbus.Byte(battery)}
    made = Device(path, ifaces)
    if scan: root.InterfacesAdded(path, made.ifaces())
    return True


def power(name, kind, state, percentage, model="", supply=False, empty=0, full=0):
    path = "/org/freedesktop/UPower/devices/" + name
    return Thing(path, {POWER: {
        "Type": dbus.UInt32(kind), "State": dbus.UInt32(state), "Percentage": float(percentage), "Model": model, "PowerSupply": supply, "IsPresent": True,
        "TimeToEmpty": dbus.Int64(empty), "TimeToFull": dbus.Int64(full), "NativePath": name, "Vendor": "", "Serial": "", "Online": False, "Energy": 0.0,
        "EnergyEmpty": 0.0, "EnergyFull": 50.0, "EnergyFullDesign": 50.0, "EnergyRate": 0.0, "Voltage": 0.0, "Capacity": 100.0, "IsRechargeable": True,
        "WarningLevel": dbus.UInt32(1), "BatteryLevel": dbus.UInt32(1), "IconName": "", "HasHistory": False, "HasStatistics": False, "Technology": dbus.UInt32(1),
        "UpdateTime": dbus.UInt64(0)}})


def command(source, _condition):
    global bluez
    words = source.readline().split()
    if not words: return True
    if words[0] == "batteries":
        for i in range(int(words[1])):
            upower.DeviceAdded(power(f"mouse{i}", 5, 2, 10 + 8 * i, f"Spare Mouse {i}").path)
    elif words[0] == "bluez": bus.release_name("org.bluez") if words[1] == "off" else bus.request_name("org.bluez")
    said("done", *words)
    return True


root = Root(bus, "/")
Manager("/org/bluez", {MANAGER: {}})
Adapter(HCI, {ADAPTER: {
    "Address": "00:00:00:00:00:00", "AddressType": "public", "Name": "testbox", "Alias": "testbox", "Class": dbus.UInt32(0), "Powered": True, "PowerState": "on",
    "Discoverable": False, "Pairable": True, "PairableTimeout": dbus.UInt32(0), "DiscoverableTimeout": dbus.UInt32(0), "Discovering": False,
    "UUIDs": dbus.Array([], signature="s")}})
device(1, "Studio Headphones", "audio-headset", True, True, 70)
device(2, "Pocket Phone", "phone", True)
device(3, "Desk Mouse", "input-mouse", True, True, 15)
device(4, "Pad Controller", "input-gaming", True)
device(5, "Big Speaker with a name that is a good deal longer than any row of the menu could ever be", "audio-card")
device(6, "", "")
device(7, "keyboard one", "input-keyboard", True)
device(8, "Laptop of Test", "computer", True)
device(9, "Zeta", "audio-headphones")
device(10, "Yota", "audio-headphones")
Thing("/org/freedesktop/UPower/devices/DisplayDevice", power("BAT0", 2, 2, 62, "X1", True, empty=11100).props)
power("AC", 1, 0, 0)
power("headset", 17, 1, 70, "Studio Headphones", full=1500)
power("mouse", 5, 2, 15.4, "Desk Mouse")
power("pad", 12, 4, 100)
upower = Upower("/org/freedesktop/UPower", {UPOWER: {"DaemonVersion": "1.90", "OnBattery": True, "LidIsClosed": False, "LidIsPresent": False}})
names = [dbus.service.BusName(n, bus) for n in ("org.bluez", UPOWER)]
if not os.path.exists("system.ctl"): os.mkfifo("system.ctl")
# open for writing too, so that it never ends
GLib.io_add_watch(os.fdopen(os.open("system.ctl", os.O_RDWR | os.O_NONBLOCK), "r"), GLib.IO_IN, command)
said("ready")
GLib.MainLoop().run()
