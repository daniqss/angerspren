"""A tray item for `bar.sh` whose menu has everything an entry can have. What it is told is printed.

    bar_tray.py ICON [menu|pixels|theme]    `menu`: only a menu; `pixels`: draws its icon; `theme`: has a directory of icons
"""
import io, os, sys, tempfile
import dbus, dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib
from PIL import Image

DBusGMainLoop(set_as_default=True)
bus = dbus.SessionBus()
ITEM, MENU, PROPS = "org.kde.StatusNotifierItem", "com.canonical.dbusmenu", "org.freedesktop.DBus.Properties"
icon, kind = sys.argv[1], (sys.argv + [""])[2]
theme = tempfile.mkdtemp()
Image.new("RGB", (32, 32), "#00ff00").save(theme + "/own-icon.png")
png = io.BytesIO()
Image.new("RGB", (16, 16), "#ff8800").save(png, "PNG")


def said(*words): print(*words, flush=True)


class Item(dbus.service.Object):
    @dbus.service.method(PROPS, in_signature="ss", out_signature="v")
    def Get(self, iface, name): return self.GetAll(iface)[name]

    @dbus.service.method(PROPS, in_signature="s", out_signature="a{sv}")
    def GetAll(self, _iface):
        sizes = [(16, [255, 255, 0, 0]), (32, [255, 0, 0, 255])] if kind == "pixels" else []
        pixels = [dbus.Struct((n, n, dbus.ByteArray(bytes(c * n * n))), signature="iiay") for n, c in sizes]
        return {
            "Id": "fake", "Title": "Fake app", "Status": "Active", "Category": "ApplicationStatus", "IconName": icon,
            "IconPixmap": dbus.Array(pixels, signature="(iiay)"), "IconThemePath": theme if kind == "theme" else "",
            "ItemIsMenu": kind == "menu", "Menu": dbus.ObjectPath("/Menu"),
        }

    @dbus.service.signal(ITEM)
    def NewIcon(self): pass

    @dbus.service.method(ITEM, in_signature="ii")
    def Activate(self, x, y): said("Activate")


class Menu(dbus.service.Object):
    @dbus.service.method(MENU, in_signature="iias", out_signature="u(ia{sv}av)")
    def GetLayout(self, parent, depth, _names):
        def node(i, props, *children):
            return dbus.Struct((i, dbus.Dictionary(props, signature="sv"), dbus.Array(children, signature="v")), signature="ia{sv}av")
        more = [node(7, {"label": "Deep"}), node(8, {"label": "Deeper", "children-display": "submenu"}, node(9, {"label": "Deepest"}))]
        entries = [
            node(1, {"label": "_Show window", "icon-name": "firefox"}), node(2, {"label": "Orange", "icon-data": dbus.ByteArray(png.getvalue())}),
            node(3, {"type": "separator"}), node(4, {"label": "Mute", "toggle-type": "checkmark", "toggle-state": 1}),
            node(5, {"label": "Radio off", "toggle-type": "radio", "toggle-state": 0}), node(10, {"label": "Radio on", "toggle-type": "radio", "toggle-state": 1}),
            node(6, {"label": "More", "children-display": "submenu"}, *more), node(11, {"label": "Hidden", "visible": False}),
            node(12, {"label": "Disabled", "enabled": False}), node(13, {"label": "A label that is much too long for the menu"}),
        ]
        by_id = {0: node(0, {"children-display": "submenu"}, *entries), 6: entries[6], 8: more[1]}
        return 1, by_id.get(int(parent), by_id[0])

    @dbus.service.method(MENU, in_signature="i", out_signature="b")
    def AboutToShow(self, _id): return False

    @dbus.service.method(MENU, in_signature="isvu")
    def Event(self, i, what, _data, _time): said("Event", i, what)

    @dbus.service.signal(MENU, signature="ui")
    def LayoutUpdated(self, revision, parent): pass


item, menu = Item(bus, "/org/ayatana/fake"), Menu(bus, "/Menu")
while not bus.name_has_owner("org.kde.StatusNotifierWatcher"): GLib.usleep(100000)
bus.get_object("org.kde.StatusNotifierWatcher", "/StatusNotifierWatcher").RegisterStatusNotifierItem(
    "/org/ayatana/fake", dbus_interface="org.kde.StatusNotifierWatcher")
said("registered")
GLib.MainLoop().run()
