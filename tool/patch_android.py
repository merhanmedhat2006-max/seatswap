#!/usr/bin/env python3
"""Patch the generated Android project before building.

Runs inside CI right after `flutter create --platforms=android`, so the Gradle
files always match the Flutter version on the runner. It:
  * sets the app label to SeatSwap,
  * adds the network permissions the app needs at runtime,
  * copies the SeatSwap launcher icons (legacy + adaptive),
  * switches off the release "vital lint" tasks.

The lint tasks are off because AGP's JavaDoc parser crashes on one plugin's Java
sources (NoSuchMethodError in JavaDocParser) and takes the release build down
with it. Lint is not part of what ships here; `flutter analyze` still runs in CI.
"""
import pathlib
import shutil
import sys

root = pathlib.Path(__file__).resolve().parent.parent
manifest = root / "android/app/src/main/AndroidManifest.xml"
res_src = root / "assets/android_res/res"
res_dst = root / "android/app/src/main/res"
root_gradle = root / "android/build.gradle.kts"
root_gradle_groovy = root / "android/build.gradle"

if not manifest.exists():
    sys.exit("AndroidManifest.xml not found - run flutter create first")

# --- manifest: label + permissions -----------------------------------------
xml = manifest.read_text(encoding="utf-8")
xml = xml.replace('android:label="seatswap"', 'android:label="SeatSwap"')
if 'android:label="SeatSwap"' not in xml:
    xml = xml.replace("<application", '<application\n        android:label="SeatSwap"', 1)

if "android.permission.INTERNET" not in xml:
    permissions = (
        '\n    <uses-permission android:name="android.permission.INTERNET"/>'
        '\n    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>'
        '\n    <uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE"'
        '\n        android:maxSdkVersion="32"/>'
        '\n    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"/>'
        '\n    <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION"/>'
        '\n    <uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>'
    )
    idx = xml.find(">")
    xml = xml[: idx + 1] + permissions + xml[idx + 1 :]
manifest.write_text(xml, encoding="utf-8")

# --- launcher icons ---------------------------------------------------------
if res_src.exists():
    for item in res_src.iterdir():
        target = res_dst / item.name
        target.mkdir(parents=True, exist_ok=True)
        for f in item.iterdir():
            shutil.copy2(f, target / f.name)

# --- release signing --------------------------------------------------------
# key.properties (written by CI from repository secrets) points at the stable
# release keystore, so every APK is signed with the same key and installs over
# the previous build. Without it the build keeps Flutter's debug signing.
app_gradle = root / "android/app/build.gradle.kts"
if app_gradle.exists():
    gradle = app_gradle.read_text(encoding="utf-8")
    if "seatswapSigning" not in gradle:
        gradle = (
            "import java.io.FileInputStream\n"
            "import java.util.Properties\n\n" + gradle
        )
        gradle += """

// SeatSwap: stable release signing.
val seatswapKeyProperties = Properties()
val seatswapKeyFile = rootProject.file("key.properties")
if (seatswapKeyFile.exists()) {
    FileInputStream(seatswapKeyFile).use { seatswapKeyProperties.load(it) }
}

android {
    signingConfigs {
        if (seatswapKeyFile.exists()) {
            create("seatswapSigning") {
                keyAlias = seatswapKeyProperties.getProperty("keyAlias")
                keyPassword = seatswapKeyProperties.getProperty("keyPassword")
                storeFile = file(seatswapKeyProperties.getProperty("storeFile"))
                storePassword = seatswapKeyProperties.getProperty("storePassword")
            }
        }
    }
    buildTypes {
        getByName("release") {
            if (seatswapKeyFile.exists()) {
                signingConfig = signingConfigs.getByName("seatswapSigning")
            }
        }
    }
}
"""
        app_gradle.write_text(gradle, encoding="utf-8")
        print("patched", app_gradle, "(release signing)")

# --- core library desugaring ------------------------------------------------
# flutter_local_notifications uses java.time, which needs desugaring on the
# Android versions SeatSwap supports.
if app_gradle.exists():
    gradle = app_gradle.read_text(encoding="utf-8")
    if "desugar_jdk_libs" not in gradle:
        gradle += """

// SeatSwap: flutter_local_notifications needs java.time desugared.
android {
    compileOptions {
        isCoreLibraryDesugaringEnabled = true
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
"""
        app_gradle.write_text(gradle, encoding="utf-8")
        print("patched", app_gradle, "(desugaring)")

# --- release lint -----------------------------------------------------------
KOTLIN_BLOCK = """
// SeatSwap: the release "vital lint" tasks crash inside AGP's JavaDoc parser on
// one plugin's Java sources, which fails the release build. Lint is not part of
// the artifact we ship, so those tasks are disabled for every module.
subprojects {
    tasks.configureEach {
        if (name.startsWith("lintVital")) {
            enabled = false
        }
    }
}
"""

GROOVY_BLOCK = """
// SeatSwap: see above - disable the crashing release lint tasks.
subprojects {
    tasks.configureEach {
        if (name.startsWith('lintVital')) {
            enabled = false
        }
    }
}
"""

if root_gradle.exists():
    text = root_gradle.read_text(encoding="utf-8")
    if "lintVital" not in text:
        root_gradle.write_text(text + KOTLIN_BLOCK, encoding="utf-8")
    print("patched", root_gradle)
elif root_gradle_groovy.exists():
    text = root_gradle_groovy.read_text(encoding="utf-8")
    if "lintVital" not in text:
        root_gradle_groovy.write_text(text + GROOVY_BLOCK, encoding="utf-8")
    print("patched", root_gradle_groovy)
else:
    sys.exit("no root build.gradle found")

print("patched", manifest)
print(xml[:500])
