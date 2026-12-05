"""Run by the build workflow after `flutter create`.

1. Adds camera + internet permissions and the app name to the Android manifest.
2. Installs the Sseddume Labs launcher icon (legacy + adaptive).
3. Writes proguard-rules.pro (keeps the camera/barcode libraries intact) and wires it into the
   release build, and switches code shrinking off. Without this, R8 renames the ML Kit classes and the
   scanner dies with "Attempt to invoke virtual method ... on a null object reference".
4. FAILS THE BUILD if the camera permission or the keep rules are missing, so a broken scanner
   can never be shipped by accident.
"""
import pathlib
import re
import shutil
import sys

manifest = pathlib.Path("android/app/src/main/AndroidManifest.xml")
text = manifest.read_text(encoding="utf-8")

perms = (
    '    <uses-permission android:name="android.permission.INTERNET"/>\n'
    '    <uses-permission android:name="android.permission.CAMERA"/>\n'
    '    <uses-feature android:name="android.hardware.camera" android:required="false"/>\n'
    '    <uses-feature android:name="android.hardware.camera.autofocus" android:required="false"/>\n'
)
if "android.permission.CAMERA" not in text:
    text = text.replace("<application", perms + "    <application", 1)

text = re.sub(r'android:label="[^"]*"', 'android:label="Sseddume Labs"', text, count=1)
manifest.write_text(text, encoding="utf-8")

if "android.permission.CAMERA" not in manifest.read_text(encoding="utf-8"):
    print("ERROR: CAMERA permission missing from AndroidManifest.xml")
    sys.exit(1)
print("---- AndroidManifest.xml ----")
print(manifest.read_text(encoding="utf-8"))

# ---- launcher icon ----
res = pathlib.Path("android/app/src/main/res")
for src in pathlib.Path("tool/icons").glob("mipmap-*"):
    dst = res / src.name
    dst.mkdir(parents=True, exist_ok=True)
    for png in src.glob("*.png"):
        shutil.copy(png, dst / png.name)

(res / "mipmap-anydpi-v26").mkdir(parents=True, exist_ok=True)
(res / "mipmap-anydpi-v26" / "ic_launcher.xml").write_text(
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
    '    <background android:drawable="@color/ic_launcher_background"/>\n'
    '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
    '</adaptive-icon>\n',
    encoding="utf-8",
)
(res / "values").mkdir(parents=True, exist_ok=True)
(res / "values" / "ic_launcher_background.xml").write_text(
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '<resources>\n'
    '    <color name="ic_launcher_background">#131722</color>\n'
    '</resources>\n',
    encoding="utf-8",
)
print("Icon installed")


# ---- keep rules for the scanner (R8 / ProGuard) ----
rules = pathlib.Path("android/app/proguard-rules.pro")
rules.write_text(
    "# Sseddume Labs: keep the camera and barcode libraries intact in release builds.\n"
    "-keep class dev.steenbakker.mobile_scanner.** { *; }\n"
    "-keep class com.google.mlkit.** { *; }\n"
    "-keep class com.google.android.gms.internal.mlkit_vision_barcode.** { *; }\n"
    "-keep class com.google.android.gms.internal.mlkit_vision_barcode_bundled.** { *; }\n"
    "-keep class com.google.android.gms.internal.mlkit_vision_common.** { *; }\n"
    "-keep class androidx.camera.** { *; }\n"
    "-dontwarn dev.steenbakker.mobile_scanner.**\n"
    "-dontwarn com.google.mlkit.**\n"
    "-dontwarn androidx.camera.**\n",
    encoding="utf-8",
)

# ---- wire the rules into the release build and turn shrinking off ----
gradle = None
for name in ("build.gradle.kts", "build.gradle"):
    cand = pathlib.Path("android/app") / name
    if cand.exists():
        gradle = cand
        break
if gradle is None:
    print("ERROR: android/app/build.gradle(.kts) not found")
    sys.exit(1)

g = gradle.read_text(encoding="utf-8")
# Newer Android Gradle Plugin versions reject 'proguard-android.txt'. If any earlier edit (ours or a manual
# one) references it, switch to the supported optimize file so the build never fails on it.
if "proguard-android.txt" in g:
    g = g.replace("proguard-android.txt", "proguard-android-optimize.txt")
    gradle.write_text(g, encoding="utf-8")
    print("Replaced deprecated proguard-android.txt reference")
if "proguard-rules.pro" not in g:
    kotlin = gradle.name.endswith(".kts")
    bt = re.search(r"buildTypes\s*\{", g)
    rel = re.search(r"release\s*\{", g[bt.end():]) if bt else None
    if not rel:
        print("ERROR: could not find the release build type in " + gradle.name)
        sys.exit(1)
    pos = bt.end() + rel.end()
    if kotlin:
        ins = (
            "\n            isMinifyEnabled = false"
            "\n            isShrinkResources = false"
            '\n            proguardFiles("proguard-rules.pro")'
        )
    else:
        ins = (
            "\n            minifyEnabled false"
            "\n            shrinkResources false"
            "\n            proguardFiles 'proguard-rules.pro'"
        )
    g = g[:pos] + ins + g[pos:]
    gradle.write_text(g, encoding="utf-8")

if "proguard-rules.pro" not in gradle.read_text(encoding="utf-8"):
    print("ERROR: keep rules are not wired into the release build")
    sys.exit(1)
print("---- " + gradle.name + " ----")
print(gradle.read_text(encoding="utf-8"))
print("Keep rules installed")
