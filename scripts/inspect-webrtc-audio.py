"""Read the already-resolved dependency sources in CI; no extra web/API calls.

A conservative symbol inventory is discovery evidence, not proof of a usable
custom outbound PCM source, thread-safety, or cross-platform availability.
"""
import json
import pathlib
import re
from urllib.parse import unquote, urljoin, urlparse

config = pathlib.Path(".dart_tool/package_config.json").resolve()
packages = json.loads(config.read_text())["packages"]
pattern = re.compile(
    r"AudioDeviceModule|AudioTrackSink|AudioFrame|CustomAudio|customAudio|"
    r"injectAudio|pushAudio|AudioProcessing|audioProcessor|audioInput|"
    r"AudioRecord|AudioSamples|onAudioFrame|AudioTrackSource",
    re.I,
)
for package in packages:
    name = package["name"]
    if name not in {"flutter_webrtc", "webrtc_interface"}:
        continue
    uri = urljoin(config.as_uri(), package["rootUri"])
    root = pathlib.Path(unquote(urlparse(uri).path))
    print(f"Audio capability inventory: {name}")
    matches = 0
    for folder in ("lib", "android/src", "ios/Classes", "common"):
        base = root / folder
        if not base.exists():
            continue
        for path in sorted(base.rglob("*")):
            if not path.is_file() or path.suffix not in {".dart", ".java", ".kt", ".h", ".m", ".mm", ".cc", ".cpp", ".swift"}:
                continue
            try:
                lines = path.read_text(errors="replace").splitlines()
            except OSError:
                continue
            for number, line in enumerate(lines, 1):
                if not pattern.search(line):
                    continue
                print(f"{path.relative_to(root)}:{number}: {line.strip()[:180]}")
                matches += 1
                if matches >= 85:
                    break
            if matches >= 85:
                break
        if matches >= 85:
            break
    print(f"Reported {matches} candidate symbol lines; inspect semantics before selecting an adapter.")
