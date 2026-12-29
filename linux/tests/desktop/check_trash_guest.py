from kit import *
p=launch(); d=Drive(); d.move(600,700); d.key("Escape"); time.sleep(.5)
rows=lambda n:351+31*n
d.drag(470,rows(9),480,rows(5)); check("drag onto folder moves",wait(lambda:ex(H+"Projects/backup.sh") and not ex(H+"backup.sh"))); time.sleep(1.2); d.key("ctrl+z"); check("undo drag",wait(lambda:ex(H+"backup.sh"))); time.sleep(1)
d.type("backup"); d.key("Delete"); check("trashed",wait(lambda:not ex(H+"backup.sh"))); time.sleep(.6)
d.click(238,423); time.sleep(1.5); d.click(480,397,0x111); time.sleep(.9); shot("/tmp/s1.png"); d.click(530,420)
check("put back",wait(lambda:ex(H+"backup.sh"))); time.sleep(1)
# guest share, then eject
d.key("ctrl+shift+k"); time.sleep(1); d.type("danlinux/public"); d.key("Return"); time.sleep(3); shot("/tmp/s2.png"); d.click(969,302) ; time.sleep(3); shot("/tmp/s3.png")
d.key("ctrl+shift+n"); time.sleep(1); d.type("From FinderBreck"); d.key("Return"); check("guest can make a folder",wait(lambda:ex("/srv/public/From FinderBreck"))); time.sleep(1.5); shot("/tmp/s4.png")
d.click(373,523); time.sleep(2.5); shot("/tmp/s5.png"); print(subprocess.run(["gio","mount","-l"],capture_output=True,text=True).stdout[-300:])
# a server that isn't there
d.key("ctrl+shift+k"); time.sleep(1); shot("/tmp/s6.png"); d.key("ctrl+a"); d.type("nosuchserver"); d.key("Return"); time.sleep(6); shot("/tmp/s7.png")
check("still running",p.poll() is None); p.terminate(); print("bad:",bad)
