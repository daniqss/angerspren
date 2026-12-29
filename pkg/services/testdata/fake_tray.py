"""A tray item with a menu. Lines on stdin change it; calls it gets are printed."""
import sys
import dbus, dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib

DBusGMainLoop(set_as_default=True)
bus = dbus.SessionBus()
ITEM, MENU, PROPS = "org.kde.StatusNotifierItem", "com.canonical.dbusmenu", "org.freedesktop.DBus.Properties"
icon, extra = "app-one", False


def said(*words):
    print("tray", *words, flush=True)


class Item(dbus.service.Object):
    @dbus.service.method(PROPS, in_signature="s", out_signature="a{sv}")
    def GetAll(self, _iface):
        pixels = dbus.Array([dbus.Struct((2, 2, dbus.ByteArray(bytes([255, 1, 2, 3] * 4))), signature="iiay")], signature="(iiay)")
        return {
            "Id": "fake", "Title": "Fake app", "Status": "Active", "Category": "ApplicationStatus", "IconName": icon,
            "IconPixmap": pixels, "ItemIsMenu": False, "Menu": dbus.ObjectPath("/Menu"),
        }

    @dbus.service.signal(ITEM)
    def NewIcon(self): pass

    @dbus.service.method(ITEM, in_signature="ii")
    def Activate(self, x, y): said("Activate", x, y)

    @dbus.service.method(ITEM, in_signature="is")
    def Scroll(self, delta, way): said("Scroll", delta, way)


class Menu(dbus.service.Object):
    @dbus.service.method(MENU, in_signature="iias", out_signature="u(ia{sv}av)")
    def GetLayout(self, _parent, _depth, _names):
        def node(i, props, *children):
            return dbus.Struct((i, dbus.Dictionary(props, signature="sv"), dbus.Array(children, signature="v")), signature="ia{sv}av")
        entries = [
            node(1, {"label": "_Show window"}), node(2, {"type": "separator"}),
            node(3, {"label": "Mute", "toggle-type": "checkmark", "toggle-state": 1, "enabled": False}),
            node(4, {"label": "More", "children-display": "submenu"}, node(5, {"label": "Deep"})),
        ]
        if extra: entries.append(node(6, {"label": "Added later"}))
        return 1, node(0, {"children-display": "submenu"}, *entries)

    @dbus.service.method(MENU, in_signature="i", out_signature="b")
    def AboutToShow(self, _id): return False

    @dbus.service.method(MENU, in_signature="isvu")
    def Event(self, i, what, _data, _time): said("Event", i, what)

    @dbus.service.signal(MENU, signature="ui")
    def LayoutUpdated(self, revision, parent): pass

    @dbus.service.signal(MENU, signature="a(ia{sv})a(ias)")
    def ItemsPropertiesUpdated(self, updated, removed): pass


def command(source, _condition):
    global icon, extra
    words = source.readline().split()
    if not words: loop.quit(); return False
    if words[0] == "icon": icon = words[1]; item.NewIcon()
    if words[0] == "grow": extra = True; menu.LayoutUpdated(2, 0)
    if words[0] == "rename": menu.ItemsPropertiesUpdated([(5, {"label": words[1]})], dbus.Array([], signature="(ias)"))
    return True


# with an argument it registers the way KDE's library does, by name; without, like Ayatana's, by path
if len(sys.argv) > 1:
    name = dbus.service.BusName(sys.argv[1], bus)
    path, given = "/StatusNotifierItem", sys.argv[1]
else:
    path = given = "/org/ayatana/fake"
item, menu = Item(bus, path), Menu(bus, "/Menu")
watcher = bus.get_object("org.kde.StatusNotifierWatcher", "/StatusNotifierWatcher")
watcher.RegisterStatusNotifierItem(given, dbus_interface="org.kde.StatusNotifierWatcher")
said("registered")
loop = GLib.MainLoop()
GLib.io_add_watch(sys.stdin, GLib.IO_IN | GLib.IO_HUP, command)
loop.run()
