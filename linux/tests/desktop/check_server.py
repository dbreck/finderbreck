from kit import *
V="/srv/files/"
subprocess.run(["rm","-rf",V+"Projects",V+"huge.log",V+"huge"]); subprocess.run(["cp","-r",H+"Projects",V]); 
if not ex(V+"big.log"): open(V+"big.log","w").write("x\n"*1000)
p=launch(); d=Drive(); d.move(600,700); d.key("Escape"); time.sleep(.5)
d.key("ctrl+shift+k"); time.sleep(1); d.type("smb://danlinux/My Files"); d.key("Return"); time.sleep(3); shot("/tmp/s1.png"); d.click(735,461); d.click(870,597); d.type("testpass"); d.key("Return"); time.sleep(2.5); shot("/tmp/s2.png")
d.type("proj"); time.sleep(.3); d.key("Delete"); time.sleep(1.2); shot("/tmp/s3.png"); d.key("Return"); time.sleep(1); check("Enter doesn't delete",ex(V+"Projects")); shot("/tmp/s4.png")
d.type("big"); time.sleep(.3); d.key("F2"); time.sleep(1); d.type("huge"); shot("/tmp/s5.png"); d.key("Return"); check("rename on server",wait(lambda:ex(V+"huge.log"))); time.sleep(1); d.key("ctrl+z"); check("undo rename",wait(lambda:ex(V+"big.log") and not ex(V+"huge.log")))
time.sleep(1); d.type("proj"); time.sleep(.3); d.key("Delete"); time.sleep(1.2); d.key("Tab"); d.key("Return"); check("delete on server",wait(lambda:not ex(V+"Projects"))); time.sleep(.8); shot("/tmp/s6.png")
check("still running",p.poll() is None); p.terminate(); print("bad:",bad)
