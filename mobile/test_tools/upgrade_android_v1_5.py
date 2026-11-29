"""Install v1.5.0, seed local account data, then verify a signed in-place upgrade."""
import os
import re
import subprocess
import time
import xml.etree.ElementTree as ET
import json
import urllib.request

APP = "tr.com.yukvinc.yukvinc_mobile.android"
ACTIVITY = f"{APP}/tr.com.yukvinc.yukvinc_mobile.MainActivity"
OLD_APK = os.environ.get("YV_PREVIOUS_APK", "/tmp/yukvinc-previous.apk")
NEW_APK = "mobile/build/app/outputs/flutter-apk/app-release.apk"


def adb(*args, check=True):
    result = subprocess.run(["adb", *args], capture_output=True, text=True,
                           timeout=45, check=check)
    return result.stdout.strip()


def nodes():
    adb("shell", "uiautomator", "dump", "/sdcard/yv-upgrade-ui.xml", check=False)
    raw = adb("shell", "cat", "/sdcard/yv-upgrade-ui.xml", check=False)
    try:
        return list(ET.fromstring(raw).iter("node"))
    except ET.ParseError:
        return []


def node_text(node):
    return (node.get("text", "") + " " + node.get("content-desc", "")).strip()


def tap_text(text, timeout=90):
    needle = text.casefold()
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        for node in nodes():
            if needle in node_text(node).casefold():
                bounds = list(map(int, re.findall(r"\d+", node.get("bounds", ""))))
                if len(bounds) == 4:
                    adb("shell", "input", "tap", str((bounds[0] + bounds[2]) // 2),
                        str((bounds[1] + bounds[3]) // 2))
                    return
        time.sleep(1)
    raise RuntimeError(f"Android screen did not show {text!r}")


def tap_account_and_check():
    tap_text("Hesabım")
    end = time.monotonic() + 60
    last = []
    while time.monotonic() < end:
        last = [node_text(node) for node in nodes() if node_text(node)]
        has_favorites = any("favori" in value.casefold() for value in last)
        has_recent = any("geçmiş" in value.casefold() for value in last)
        ones = sum(bool(re.search(r"(^|\D)1(\D|$)", value)) for value in last)
        if has_favorites and has_recent:
            if ones >= 2:
                return last
        time.sleep(1)
    raise RuntimeError(f"Favorite/recent counts were not preserved: {last}")


def screenshot(path):
    remote = "/sdcard/yukvinc-upgrade-screen.png"
    adb("shell", "screencap", "-p", remote)
    adb("pull", remote, path)


def public_listing_id():
    # Use an existing public listing so the app's normal stale-ID cleanup
    # retains the seeded favorite and history during both launches. This is a
    # read-only feed request; contact routes are never called by this test.
    request = urllib.request.Request(
        "https://yukvinc.com.tr/api/listings?limit=20&sort=newest",
        headers={"Accept": "application/json", "User-Agent": "YukVinc-Android-Upgrade-Test"},
    )
    with urllib.request.urlopen(request, timeout=20) as response:
        body = json.load(response)
    items = body.get("items") if isinstance(body, dict) else None
    if not isinstance(items, list):
        raise RuntimeError("Public listing feed did not return an items list")
    for item in items:
        if isinstance(item, dict) and isinstance(item.get("id"), str) and item["id"]:
            return item["id"]
    raise RuntimeError("Public listing feed had no listing ID for upgrade test")


if not os.path.isfile(OLD_APK) or not os.path.isfile(NEW_APK):
    raise RuntimeError("Both the v1.5.0 APK and the new release APK are required")

os.makedirs("mobile/build/screenshots", exist_ok=True)
adb("root")
adb("wait-for-device")
adb("uninstall", APP, check=False)
adb("install", OLD_APK)
adb("shell", "am", "start", "-W", "-n", ACTIVITY)
time.sleep(4)
screenshot_path = "mobile/build/screenshots"
screenshot(f"{screenshot_path}/07-android14-v1.5-home.png")
adb("shell", "am", "force-stop", APP)

# Seed the exact SharedPreferences names used by v1.5.0. The Android plugin
# imports string sets as Dart string lists. Seed after the old app launch so its
# normal startup cannot prune test IDs before the in-place update is exercised.
listing_id = public_listing_id()
prefs = ET.Element("map")
for key, value in [
    ("flutter.yukvinc.favorite_listing_ids", listing_id),
    ("flutter.yukvinc.recent_listing_ids", listing_id),
]:
    group = ET.SubElement(prefs, "set", {"name": key})
    ET.SubElement(group, "string").text = value
ET.indent(prefs)
seed = "/tmp/yv-upgrade-preferences.xml"
ET.ElementTree(prefs).write(seed, encoding="utf-8", xml_declaration=True)
adb("push", seed, "/data/local/tmp/yv-upgrade-preferences.xml")
directory = f"/data/user/0/{APP}/shared_prefs"
adb("shell", "mkdir", "-p", directory)
adb("shell", "cp", "/data/local/tmp/yv-upgrade-preferences.xml",
    f"{directory}/FlutterSharedPreferences.xml")
uid = adb("shell", "stat", "-c", "%u", f"/data/user/0/{APP}")
adb("shell", "chown", f"{uid}:{uid}", f"{directory}/FlutterSharedPreferences.xml")
adb("shell", "chmod", "660", f"{directory}/FlutterSharedPreferences.xml")

adb("shell", "am", "start", "-W", "-n", ACTIVITY)
time.sleep(4)
preferences_path = f"{directory}/FlutterSharedPreferences.xml"
preferences_before = adb("shell", "cat", preferences_path)
if listing_id not in preferences_before:
    raise RuntimeError("v1.5.0 did not retain its seeded local listing data")
print("v1.5.0 favorites and recent-history entries are present in local app data.")

adb("install", "-r", NEW_APK)
adb("shell", "am", "start", "-W", "-n", ACTIVITY)
time.sleep(4)
screenshot(f"{screenshot_path}/08-android14-yukvinc-home.png")
account_after = tap_account_and_check()
preferences_after = adb("shell", "cat", preferences_path)
if listing_id not in preferences_after:
    raise RuntimeError("In-place upgrade lost the saved favorite/history listing")
screenshot(f"{screenshot_path}/09-android14-hesabim-upgrade.png")

package = adb("shell", "dumpsys", "package", APP)
version = re.search(r"versionCode=(\d+)", package)
if version is None or int(version.group(1)) <= 18:
    raise RuntimeError(f"Installed package did not upgrade past versionCode 18: {version}")
print("In-place 1.5.0 upgrade preserved favorites and recent history:", account_after)
