"""Source-only public repository filename guard (not a secret/content audit)."""
import argparse
from pathlib import Path, PurePosixPath
import subprocess
import sys
import unittest

ROOT = Path(__file__).resolve().parent.parent
BLOCKED_EXTENSIONS = {
    ".apk", ".aab", ".ipa", ".keystore", ".jks", ".p12", ".pfx",
    ".mobileprovision", ".pem", ".key", ".log", ".wav", ".mp3", ".m4a",
    ".aac", ".flac", ".ogg", ".opus", ".mp4", ".mov", ".mkv",
}
BLOCKED_NAMES = {"key.properties", "local.properties", "google-services.json", "googleservice-info.plist"}
BLOCKED_DIRS = {".dart_tool", "build", "coverage", "secrets", "private"}

def blocked(path):
    parts = [part.lower() for part in PurePosixPath(path).parts]
    if not parts:
        return False
    name = parts[-1]
    return (
        any(part in BLOCKED_DIRS for part in parts[:-1])
        or name in BLOCKED_NAMES
        or (name == ".env" or (name.startswith(".env.") and name != ".env.example"))
        or PurePosixPath(name).suffix in BLOCKED_EXTENSIONS
    )

class PolicyTests(unittest.TestCase):
    def test_blocks_sensitive_and_distribution_files(self):
        for name in ("apps/mobile/build/app-release.APK", "private/routes.json",
                     "assets/song.wav", "secret.p12", "config/.env.prod",
                     "apps/mobile/android/key.properties", "secrets/token.txt",
                     "my-signing.pem"):
            with self.subTest(name=name):
                self.assertTrue(blocked(name))

    def test_allows_source_and_documentation(self):
        for name in ("apps/mobile/lib/main.dart", "tests/native/studio_mixer_test.cpp",
                     "docs/architecture/p10-beta-readiness.md", ".env.example",
                     "scripts/check-source-release.py"):
            with self.subTest(name=name):
                self.assertFalse(blocked(name))

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--filesystem", action="store_true",
                        help="Check a source-only local copy when Git metadata is absent")
    args = parser.parse_args()
    if not unittest.TextTestRunner(stream=sys.stdout).run(
            unittest.defaultTestLoader.loadTestsFromTestCase(PolicyTests)).wasSuccessful():
        return 1
    if args.filesystem:
        paths = [file.relative_to(ROOT).as_posix() for file in ROOT.rglob("*") if file.is_file()]
    else:
        raw = subprocess.check_output(["git", "ls-files", "-z"], cwd=ROOT)
        paths = [path.decode("utf-8", errors="surrogateescape") for path in raw.split(b"\0") if path]
    count = sum(blocked(path) for path in paths)
    if count:
        # Do not print private filenames into a public CI log.
        print(f"Source-only filename policy failed: {count} blocked tracked path(s). Inspect locally.")
        return 1
    print(f"Source-only filename policy passed ({len(paths)} paths). Not a content/secret scan.")
    return 0

if __name__ == "__main__":
    sys.exit(main())
