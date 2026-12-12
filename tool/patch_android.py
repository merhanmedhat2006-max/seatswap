#!/usr/bin/env python3
"""Patch the generated Android project: app label, permissions, launcher icons.

Runs inside CI after `flutter create --platforms=android`, so the Gradle files
always match the Flutter version on the runner.
"""
import pathlib
import shutil
import sys

root = pathlib.Path(__file__).resolve().parent.parent
manifest = root / "android/app/src/main/AndroidManifest.xml"
res_src = root / "assets/android/res"
res_dst = root / "android/app/src/main/res"

if not manifest.exists():
    sys.exit("AndroidManifest.xml not found - run flutter create first")

xml = manifest.read_text(encoding="utf-8")

xml = xml.replace('android:label="seatswap"', 'android:label="SeatSwap"')
if 'android:label="SeatSwap"' not in xml:
    xml = xml.replace("<application", '<application\n        android:label="SeatSwap"', 1)

permissions = (
    '    <uses-permission android:name="android.permission.INTERNET"/>\n'
    '    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>\n'
    '    <uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE"\n'
    '        android:maxSdkVersion="32"/>\n'
)
if "android.permission.INTERNET" not in xml:
    xml = xml.replace("<manifest", "<manifest", 1)
    idx = xml.find(">")
    xml = xml[: idx + 1] + "\n" + permissions + xml[idx + 1 :]

manifest.write_text(xml, encoding="utf-8")

if res_src.exists():
    for item in res_src.iterdir():
        target = res_dst / item.name
        target.mkdir(parents=True, exist_ok=True)
        for f in item.iterdir():
            shutil.copy2(f, target / f.name)

print("patched:", manifest)
print(xml[:600])
