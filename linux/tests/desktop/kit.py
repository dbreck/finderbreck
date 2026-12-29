import subprocess,time,sys,os,json; sys.path.insert(0,"/lx")
import gi; gi.require_version("Gdk","4.0"); gi.require_version("Gtk","4.0")
from drive import *
os.environ["PYTHONPATH"]=os.environ.get("FBPATH","/src/linux"); os.environ["PYTHONDONTWRITEBYTECODE"]="1"
H=os.path.expanduser("~/"); ex=os.path.exists; bad=[]
def check(name,ok,extra=""):
    print(("ok   " if ok else "FAIL ")+name,extra if not ok else ""); ok or bad.append(name)
def launch(*args,wait=3.5):
    log=open("/tmp/app.log","a"); p=subprocess.Popen((["finderbreck"] if ex("/usr/bin/finderbreck") else ["python3","-m","finderbreck"])+list(args),stdout=log,stderr=log); time.sleep(wait); return p
def wait(f,t=6):
    e=time.time()+t
    while time.time()<e:
        if f(): return True
        time.sleep(.1)
    return False
def clip():
    return subprocess.run(["python3","/lx/clip.py"],capture_output=True,text=True).stdout
