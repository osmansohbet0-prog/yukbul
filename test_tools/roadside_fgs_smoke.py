import re,subprocess,time,xml.etree.ElementTree as ET
APP="tr.com.yukvinc.yukvinc_mobile.fgssmoke"
ACTIVITY="tr.com.yukvinc.yukvinc_mobile.MainActivity"
def adb(*args,check=True):
    return subprocess.run(["adb",*args],capture_output=True,text=True,timeout=45,check=check).stdout.strip()
def labels():
    adb("shell","uiautomator","dump","/sdcard/yv-fgs.xml",check=False)
    try:return list(ET.fromstring(adb("shell","cat","/sdcard/yv-fgs.xml",check=False)).iter("node"))
    except ET.ParseError:return []
def find(text,tap=False,timeout=45):
    end=time.monotonic()+timeout
    while time.monotonic()<end:
        for n in labels():
            if text in (n.get("text","")+" "+n.get("content-desc","")):
                if tap:
                    b=list(map(int,re.findall(r"\d+",n.get("bounds",""))))
                    if len(b)==4:adb("shell","input","tap",str((b[0]+b[2])//2),str((b[1]+b[3])//2))
                return
        time.sleep(1)
    raise AssertionError("Missing UI label "+text+"; last="+str([n.get("text","") for n in labels()]))
def service():
    return adb("shell","dumpsys","activity","services",APP)
def foreground():
    s=service()
    return "GeolocatorLocationService" in s and ("isForeground=true" in s or "foregroundServiceType=0x00000008" in s)
def wait_state(expected,timeout=45):
    end=time.monotonic()+timeout
    while time.monotonic()<end:
        if foreground()==expected:return
        time.sleep(1)
    raise AssertionError("Foreground mismatch: "+service())
def notification():
    active=adb("shell","cmd","notification","list",check=False)
    return any(APP in line for line in active.splitlines())
def wait_notification(expected,timeout=45):
    end=time.monotonic()+timeout
    while time.monotonic()<end:
        if notification()==expected:return
        time.sleep(1)
    dump=adb("shell","dumpsys","notification","--noredact",check=False)
    relevant=[line for line in dump.splitlines() if APP in line or "YükVinç" in line or "Yol Yardım" in line]
    raise AssertionError("Notification state did not match; diagnostic lines: "+str(relevant[-25:]))
adb("install","-g","mobile/build/app/outputs/flutter-apk/app-debug.apk")
for permission in ["ACCESS_FINE_LOCATION","ACCESS_COARSE_LOCATION","POST_NOTIFICATIONS"]:
    adb("shell","pm","grant",APP,"android.permission."+permission,check=False)
adb("emu","geo","fix","32.85","39.9",check=False)
adb("shell","am","start","-W","-n",APP+"/"+ACTIVITY)
find("START SHARE",tap=True)
find("SHARING STARTED")
wait_state(True)
wait_notification(True)
adb("shell","cmd","statusbar","expand-notifications",check=False)
find("YükVinç Yol Yardım",timeout=30)
adb("shell","cmd","statusbar","collapse",check=False)
adb("shell","input","keyevent","3")
time.sleep(10)
assert foreground(),"Service stopped when app went to background"
wait_notification(True)
adb("shell","am","start","-W","-n",APP+"/"+ACTIVITY)
find("STOP SHARE",tap=True)
find("SHARING STOPPED")
wait_state(False)
wait_notification(False)
print("Android 14: foreground location service and ongoing notification persisted in background and stopped explicitly; no production requests.")
