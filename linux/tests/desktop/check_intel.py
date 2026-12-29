from kit import *
import json
p=launch(wait=12); print("alive",p.poll() is None); d=Drive(); d.move(600,700); d.key("Escape"); time.sleep(1)
def go(t): d.type(t); d.key("Return"); time.sleep(2)
d.key("ctrl+shift+n"); time.sleep(2); d.type("Made Here"); d.key("Return"); check("new folder",wait(lambda:ex(H+"Made Here"),10)); time.sleep(2)
d.type("backup"); d.key("F2"); time.sleep(2); d.type("nightly"); d.key("Return"); check("rename",wait(lambda:ex(H+"nightly.sh"),10)); time.sleep(2)
d.key("Delete"); check("trash",wait(lambda:not ex(H+"nightly.sh"),10)); time.sleep(1.5); d.key("ctrl+z"); check("undo",wait(lambda:ex(H+"nightly.sh"),10)); time.sleep(2)
d.type("nightly"); d.key("ctrl+c"); time.sleep(1); go("proj"); d.key("ctrl+v"); check("copy and paste",wait(lambda:ex(H+"Projects/nightly.sh"),10)); time.sleep(1)
d.key("F4"); time.sleep(3); d.type("uname -m > ~/arch.txt"); d.key("Return"); check("terminal",wait(lambda:ex(H+"arch.txt"),8)); print(open(H+"arch.txt").read().strip()); d.key("F4"); time.sleep(1)
d.key("alt+Home"); time.sleep(2); go("pic"); go("dest"); d.key("ctrl+2"); time.sleep(5); d.type("beach 2"); d.key("space"); time.sleep(4); check("still running with thumbnails and Quick Look",p.poll() is None); d.key("space")
p.terminate(); print("bad:",bad)
