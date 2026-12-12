#!/usr/bin/env python3
"""Bump the compileSdk of plugin modules that are still on an old one.

Some pub plugins pin compileSdk 33 while their androidx dependencies now require
34 or later, which fails the release build at checkReleaseAarMetadata. Flutter's
own app module already uses the SDK's default, so only the plugin modules in the
pub cache need this. Idempotent: it only raises a number, never lowers it.
"""
import glob
import os
import re

TARGET = 35

home = os.path.expanduser("~")
paths = sorted(
    glob.glob(os.path.join(home, ".pub-cache", "hosted", "pub.dev", "*", "android", "build.gradle"))
    + glob.glob(os.path.join(home, ".pub-cache", "hosted", "pub.dev", "*", "android", "build.gradle.kts"))
)

pattern = re.compile(r"(compileSdk(?:Version)?\s*=?\s*)(\d+)")


def bump(match):
    value = int(match.group(2))
    return "%s%d" % (match.group(1), max(value, TARGET))


changed = 0
for path in paths:
    text = open(path, encoding="utf-8").read()
    new = pattern.sub(bump, text)
    if new != text:
        open(path, "w", encoding="utf-8").write(new)
        print("bumped compileSdk in", path)
        changed += 1

print("scanned %d plugin modules, bumped %d" % (len(paths), changed))
