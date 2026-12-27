#!/usr/bin/env python3
"""Stage disposable Android runner *source* using the pinned Flutter SDK.

No gradle invocation, native cross-build, signing, install, package or upload.
The repo remains source-only. This checks template/policy/plugin resolution,
not the Android merged manifest, Gradle configuration or runtime behavior.
"""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parent.parent
FLUTTER = "3.50.4"
ANDROID = "http://schemas.android.com/apk/res/android"
TOOLS = "http://schemas.android.com/tools"
A = "{" + ANDROID + "}"
T = "{" + TOOLS + "}"
ET.register_namespace("android", ANDROID)
ET.register_namespace("tools", TOOLS)
PERMISSIONS = {
    "android.permission.INTERNET",
    "android.permission.ACCESS_NETWORK_STATE",
    "android.permission.RECORD_AUDIO",
    "android.permission.CAMERA",
    "android.permission.ACCESS_COARSE_LOCATION",
    "android.permission.ACCESS_FINE_LOCATION",
}
FEATURES = {"android.hardware.camera", "android.hardware.microphone",
            "android.hardware.camera.autofocus"}
REQUIRED_PLUGINS = {"tes_program_audio", "flutter_webrtc", "geolocator_android",
                    "path_provider_android", "file_selector_android"}


def ensure_permission(root, name):
    if not any(e.get(A + "name") == name for e in root.findall("uses-permission")):
        root.insert(0, ET.Element("uses-permission", {A + "name": name}))


def apply_manifest_policy(main_path, debug_path):
    main = ET.parse(main_path)
    main_root = main.getroot()
    application = main_root.find("application")
    if application is None or application.find("activity") is None:
        raise ValueError("Unexpected Flutter Android template (missing launcher)")
    for name in sorted(PERMISSIONS):
        ensure_permission(main_root, name)
    for name in sorted(FEATURES):
        feature = next((e for e in main_root.findall("uses-feature")
                        if e.get(A + "name") == name), None)
        if feature is None:
            feature = ET.Element("uses-feature", {A + "name": name})
            main_root.insert(0, feature)
        feature.set(A + "required", "false")
    application.set(A + "label", "TES Local Pilot")
    application.set(A + "allowBackup", "false")
    application.set(A + "fullBackupContent", "false")
    application.set(A + "usesCleartextTraffic", "false")
    # Debug-only cleartext for the dynamically assigned private LAN signaling
    # addresses. Transport and trust rules are not production identity proof.
    ET.indent(main, space="    ")
    main.write(main_path, encoding="utf-8", xml_declaration=True)
    debug = ET.parse(debug_path)
    debug_root = debug.getroot()
    debug_app = debug_root.find("application")
    if debug_app is None:
        debug_app = ET.SubElement(debug_root, "application")
    debug_app.set(A + "usesCleartextTraffic", "true")
    debug_app.set(A + "networkSecurityConfig", "@xml/tes_pilot_debug_network")
    replacements = set(filter(None, (debug_app.get(T + "replace") or "").split(",")))
    replacements.add("android:usesCleartextTraffic")
    debug_app.set(T + "replace", ",".join(sorted(replacements)))
    resource = debug_path.parent / "res" / "xml" / "tes_pilot_debug_network.xml"
    resource.parent.mkdir(parents=True, exist_ok=True)
    resource.write_text("""<?xml version="1.0" encoding="utf-8"?>
<network-security-config>
    <base-config cleartextTrafficPermitted="true">
        <trust-anchors><certificates src="system" /></trust-anchors>
    </base-config>
</network-security-config>
""", encoding="utf-8")
    ET.indent(debug, space="    ")
    debug.write(debug_path, encoding="utf-8", xml_declaration=True)


def apply_gradle_policy(path):
    # Exact template Kotlin DSL expected from the pinned SDK. Fail loudly on
    # template drift; do not attempt an unreviewed Gradle migration.
    text = path.read_text(encoding="utf-8")
    for original, replacement in [
        ("compileSdk = flutter.compileSdkVersion", "compileSdk = maxOf(flutter.compileSdkVersion, 36)"),
        ("minSdk = flutter.minSdkVersion", "minSdk = maxOf(flutter.minSdkVersion, 23)"),
    ]:
        if text.count(original) != 1:
            raise ValueError("Unexpected Flutter Android Gradle template")
        text = text.replace(original, replacement)
    # No pilot release signing configured. Do not ship a template release
    # signed with the debug key. This is source policy, not Gradle validation.
    debug_signing = 'signingConfig = signingConfigs.getByName("debug")'
    if debug_signing in text:
        text = text.replace(debug_signing, "// No release signing in source-only pilot.")
    path.write_text(text, encoding="utf-8")


def check_manifest_policy(main_path, debug_path):
    main = ET.parse(main_path).getroot()
    app = main.find("application")
    assert app is not None and app.get(A + "usesCleartextTraffic") == "false"
    assert app.get(A + "allowBackup") == "false" and app.get(A + "fullBackupContent") == "false"
    declared = {p.get(A + "name") for p in main.findall("uses-permission")}
    assert PERMISSIONS <= declared
    assert "android.permission.ACCESS_BACKGROUND_LOCATION" not in declared
    assert "android.permission.MANAGE_EXTERNAL_STORAGE" not in declared
    assert all(any(f.get(A + "name") == name and f.get(A + "required") == "false"
                   for f in main.findall("uses-feature")) for name in FEATURES)
    debug = ET.parse(debug_path).getroot().find("application")
    assert debug is not None and debug.get(A + "usesCleartextTraffic") == "true"
    assert debug.get(A + "networkSecurityConfig") == "@xml/tes_pilot_debug_network"
    net = ET.parse(debug_path.parent / "res/xml/tes_pilot_debug_network.xml").getroot()
    base = net.find("base-config")
    assert base is not None and base.get("cleartextTrafficPermitted") == "true"
    assert [x.get("src") for x in base.findall("trust-anchors/certificates")] == ["system"]


class PolicyTests(unittest.TestCase):
    def test_permissions_cleartext_scope_and_backup(self):
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            main, debug = base / "main/AndroidManifest.xml", base / "debug/AndroidManifest.xml"
            main.parent.mkdir()
            debug.parent.mkdir()
            main.write_text(f'<manifest xmlns:android="{ANDROID}"><application><activity android:name=".MainActivity"/></application></manifest>')
            debug.write_text(f'<manifest xmlns:android="{ANDROID}"><uses-permission android:name="android.permission.INTERNET"/></manifest>')
            apply_manifest_policy(main, debug)
            check_manifest_policy(main, debug)
            assert ET.parse(main).getroot().find("application/activity").get(A + "name") == ".MainActivity"
            apply_manifest_policy(main, debug)
            self.assertEqual(len(ET.parse(main).getroot().findall("uses-permission")), len(PERMISSIONS))

    def test_gradle_policy_and_template_drift(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "build.gradle.kts"
            path.write_text('compileSdk = flutter.compileSdkVersion\nminSdk = flutter.minSdkVersion\nsigningConfig = signingConfigs.getByName("debug")\n')
            apply_gradle_policy(path)
            self.assertIn("maxOf(flutter.minSdkVersion, 23)", path.read_text())
            self.assertNotIn('signingConfig = signingConfigs.getByName("debug")', path.read_text())
            with self.assertRaises(ValueError):
                apply_gradle_policy(path)


def run_stage(stage):
    info = json.loads(subprocess.check_output(["flutter", "--version", "--machine"], text=True))
    if info.get("frameworkVersion") != FLUTTER:
        raise RuntimeError("Use the exact Flutter SDK version pinned in CI")
    mobile = stage / "apps/mobile"
    mobile.parent.mkdir(parents=True)
    subprocess.run(["flutter", "create", "--platforms=android", "--no-pub",
                    "--project-name=tour_experience_studio", "--org=org.tourexperience",
                    str(mobile)], check=True)
    # Keep the template runner only, never replace the actual application
    # implementation with sample content. Preserve local plugin layout/CMake.
    source = ROOT / "apps/mobile"
    for name in ("lib", "test", "plugins", "bin"):
        dest = mobile / name
        if dest.exists():
            shutil.rmtree(dest)
        shutil.copytree(source / name, dest, ignore=shutil.ignore_patterns(
            ".dart_tool", "build", "coverage", ".git", "local.properties", "*.apk", "*.aab", "*.ipa"))
    for name in ("pubspec.yaml", "analysis_options.yaml", "pubspec.lock"):
        if (source / name).is_file():
            shutil.copy2(source / name, mobile / name)
    shutil.copytree(ROOT / "native/audio", stage / "native/audio")
    android = mobile / "android/app"
    main = android / "src/main/AndroidManifest.xml"
    debug = android / "src/debug/AndroidManifest.xml"
    apply_manifest_policy(main, debug)
    check_manifest_policy(main, debug)
    apply_gradle_policy(android / "build.gradle.kts")

    # Only resolve the same cached dependencies already used in source CI.
    subprocess.run(["flutter", "pub", "get", "--offline"], cwd=mobile, check=True)
    data = json.loads((mobile / ".flutter-plugins-dependencies").read_text())
    plugins = {entry["name"]: entry for entry in data["plugins"]["android"]}
    missing = REQUIRED_PLUGINS - plugins.keys()
    if missing:
        raise RuntimeError("Required Android plugin source resolution missing: " + ", ".join(sorted(missing)))
    plugin = mobile / "plugins/tes_program_audio"
    assert Path(plugins["tes_program_audio"]["path"]).resolve() == plugin.resolve()
    assert (plugin / "android/../../../../../native/audio/tour_program_session.cpp").resolve().is_file()
    for filename in ("lib/main.dart", "lib/program/program_platform.dart", "pubspec.yaml"):
        assert (mobile / filename).read_bytes() == (source / filename).read_bytes()
    if any(p.suffix.lower() in {".apk", ".aab", ".ipa", ".keystore", ".jks"}
           for p in stage.rglob("*") if p.is_file()):
        raise RuntimeError("Unexpected distribution or signing artifact in source staging")
    print("PASS: disposable Android pilot runner source, manifest policy and five plugin resolutions; no Gradle/NDK build, signing or device test.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--self-test", action="store_true", help="Manifest/Gradle policy tests only; no Flutter needed")
    args = parser.parse_args()
    success = unittest.TextTestRunner().run(unittest.defaultTestLoader.loadTestsFromTestCase(PolicyTests)).wasSuccessful()
    if not success:
        return 1
    if not args.self_test:
        with tempfile.TemporaryDirectory(prefix="tes-runner-source-") as tmp:
            run_stage(Path(tmp))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
