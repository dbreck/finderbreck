from kit import *
import hashlib,json,stat
p=launch(); d=Drive(); d.move(600,700); d.key("Escape"); time.sleep(.5)
rows=lambda n:351+31*n   # screen y of a list row
# Order: Desktop Documents Downloads Music Pictures Projects Public Templates Videos backup.sh
d.click(480,rows(9),0x111); time.sleep(.8); shot("/tmp/s1.png"); d.key("Escape"); time.sleep(.5)
def palette(text):
    d.key("ctrl+k"); time.sleep(.8); d.type(text); time.sleep(.4); d.key("Return"); time.sleep(1.2)
d.type("proj"); palette("compress to .zip"); check("zip",wait(lambda:ex(H+"Projects.zip"))); time.sleep(1)
d.key("ctrl+z"); check("undo zip goes to trash",wait(lambda:not ex(H+"Projects.zip"))); time.sleep(1)
d.type("proj"); palette("compress to .tar"); check("tar.gz",wait(lambda:ex(H+"Projects.tar.gz"))); time.sleep(1)
d.type("projects.tar"); palette("extract"); check("extract makes a new folder",wait(lambda:ex(H+"Projects 2/package.json") or ex(H+"Projects 2/Projects/package.json")),str(os.listdir(H))); time.sleep(1)
d.type("backup"); palette("sha"); time.sleep(.5); shot("/tmp/s2.png"); d.key("Escape"); time.sleep(.5)
d.type("backup"); palette("permissions"); shot("/tmp/s3.png"); d.key("Escape"); time.sleep(.5)
# find
d.key("ctrl+f"); time.sleep(1); d.type("readme"); time.sleep(2.5); shot("/tmp/s4.png"); d.key("Escape"); time.sleep(.6)
d.key("ctrl+comma"); time.sleep(1.2); shot("/tmp/s5.png"); d.key("Escape"); time.sleep(.6)
d.key("ctrl+question"); time.sleep(1.2); shot("/tmp/s6.png"); d.key("Escape"); time.sleep(.6)
# trash + put back
d.key("alt+Home"); time.sleep(1); d.type("backup"); d.key("Delete"); check("trashed",wait(lambda:not ex(H+"backup.sh"))); time.sleep(.6)
d.click(238,423); time.sleep(1.5); d.type("backup"); d.click(480,rows(1),0x111); time.sleep(.8); shot("/tmp/s7.png"); d.key("Escape"); time.sleep(.3); d.type("backup"); palette("nothing") if False else None
check("still running",p.poll() is None); p.terminate(); print("bad:",bad)
