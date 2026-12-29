"""Fake batteries, network and bluetooth for `bar.sh`, in the test VM only: it owns names on the system bus.

    bar_mocks.py start|stop SERVICE    battery PERCENT STATE    wifi STRENGTH|off    cable on|off    device NAME on|off
"""
import subprocess, sys, time
import dbus

MOCK = "org.freedesktop.DBus.Mock"
UP, NM, BZ = "org.freedesktop.UPower", "org.freedesktop.NetworkManager", "org.bluez"
NAMES = {"upower": UP, "networkmanager": NM, "bluez5": BZ}
bus = dbus.SystemBus()


def at(name, path, iface=MOCK): return dbus.Interface(bus.get_object(name, path, introspect=False), iface)


def variants(props): return dbus.Dictionary(props, signature="sv")


def start(template):
    subprocess.Popen([sys.executable, "-m", "dbusmock", "--system", "--template", template], stdout=subprocess.DEVNULL)
    while not bus.name_has_owner(NAMES[template]): time.sleep(0.1)
    if template == "upower":
        at(UP, "/org/freedesktop/UPower/devices/DisplayDevice").AddProperty(UP + ".Device", "PowerSupply", False)
    if template == "networkmanager":
        root = at(NM, "/org/freedesktop/NetworkManager")
        # quickshell asks this way, to compare with mandra
        root.AddMethod(NM, "GetAllDevices", "", "ao", "ret = [k for k in objects.keys() if '/Devices/' in k]")
        wlan = root.AddWiFiDevice("wlan0", "wlan0", dbus.UInt32(100))
        root.AddEthernetDevice("eth0", "eth0", dbus.Int32(30))
        root.AddAccessPoint(wlan, "ap0", "test net", "00:00:00:00:00:00", dbus.UInt32(2), dbus.UInt32(2412), dbus.UInt32(54), dbus.Byte(60), dbus.UInt32(0x188))
        at(NM, wlan).AddProperty(NM + ".Device.Wireless", "ActiveAccessPoint", dbus.ObjectPath("/"))
    if template == "bluez5":
        at(BZ, "/", "org.bluez.Mock").AddAdapter("hci0", "box")


def stop(template): subprocess.run(["pkill", "-f", "dbusmock.*" + template], check=False)


def battery(level, state):
    at(UP, "/org/freedesktop/UPower/devices/DisplayDevice").UpdateProperties(UP + ".Device", variants({
        "PowerSupply": True, "Type": dbus.UInt32(2), "State": dbus.UInt32(int(state)), "IsPresent": True, "Percentage": float(level)}))


def wifi(strength):
    wlan, ap = "/org/freedesktop/NetworkManager/Devices/wlan0", "/org/freedesktop/NetworkManager/AccessPoint/ap0"
    if strength != "off": at(NM, ap).UpdateProperties(NM + ".AccessPoint", {"Strength": dbus.Byte(int(strength))})
    at(NM, wlan).UpdateProperties(NM + ".Device.Wireless", {"ActiveAccessPoint": "/" if strength == "off" else ap})


def cable(on):
    at(NM, "/org/freedesktop/NetworkManager/Devices/eth0").UpdateProperties(NM + ".Device", {"State": dbus.UInt32(100 if on == "on" else 30)})


def device(name, on):
    path = "/org/bluez/hci0/dev_00_00_00_00_00_01"
    if name != "-": path = at(BZ, "/", "org.bluez.Mock").AddDevice("hci0", "00:00:00:00:00:01", name)
    at(BZ, path).UpdateProperties("org.bluez.Device1", variants({"Paired": True, "Connected": on == "on"}))


globals()[sys.argv[1]](*sys.argv[2:])
