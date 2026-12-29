"""An MPRIS player calling itself Spotify. `track TITLE [ART_URL]` and `status STATUS` on stdin change it."""
import sys
import dbus, dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib

DBusGMainLoop(set_as_default=True)
bus = dbus.SessionBus()
ROOT, PLAYER, PROPS = "org.mpris.MediaPlayer2", "org.mpris.MediaPlayer2.Player", "org.freedesktop.DBus.Properties"


def metadata(title, art=None):
    return dbus.Dictionary({
        "mpris:trackid": "/t/1", "xesam:title": title, "xesam:album": "Album", "xesam:artist": ["One", "Two"], "mpris:artUrl": art or "https://art/" + title,
    }, signature="sv")


state = {
    "Metadata": metadata("First"), "PlaybackStatus": "Playing", "CanGoNext": True, "CanGoPrevious": False, "CanPlay": True, "CanPause": True, "CanControl": True,
}


class Player(dbus.service.Object):
    @dbus.service.method(PROPS, in_signature="s", out_signature="a{sv}")
    def GetAll(self, iface): return {"Identity": "Spotify"} if iface == ROOT else state

    @dbus.service.signal(PROPS, signature="sa{sv}as")
    def PropertiesChanged(self, iface, changed, invalidated): pass

    @dbus.service.method(PLAYER)
    def Next(self): print("player Next", flush=True)

    @dbus.service.method(PLAYER)
    def Previous(self): print("player Previous", flush=True)

    @dbus.service.method(PLAYER)
    def Play(self): print("player Play", flush=True)

    @dbus.service.method(PLAYER)
    def Pause(self): print("player Pause", flush=True)


def command(source, _condition):
    words = source.readline().split()
    if not words: loop.quit(); return False
    change = {"Metadata": metadata(*words[1:])} if words[0] == "track" else {"PlaybackStatus": words[1]}
    state.update(change)
    player.PropertiesChanged(PLAYER, change, [])
    return True


name = dbus.service.BusName("org.mpris.MediaPlayer2.spotify", bus)
player = Player(bus, "/org/mpris/MediaPlayer2")
print("player ready", flush=True)
loop = GLib.MainLoop()
GLib.io_add_watch(sys.stdin, GLib.IO_IN | GLib.IO_HUP, command)
loop.run()
