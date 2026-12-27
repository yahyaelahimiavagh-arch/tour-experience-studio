"""Compile our host diagnostic against exact resolved Flutter adapter sources.

The upstream WebRTC AAR factory is replaced by a signature-only fixture. The
actual plugin adapter/controller are compiled (not copied into this project).
No Android Gradle build, microphone, or real WebRTC native callback occurs.
"""
import json
from pathlib import Path
import subprocess
import tempfile
from urllib.parse import unquote, urljoin, urlparse

repo = Path(__file__).resolve().parent.parent
config = repo / 'apps/mobile/.dart_tool/package_config.json'
package = next(p for p in json.loads(config.read_text())['packages'] if p['name'] == 'flutter_webrtc')
root = Path(unquote(urlparse(urljoin(config.as_uri(), package['rootUri'])).path))
upstream = root / 'android/src/main/java/com/cloudwebrtc/webrtc/audio'
with tempfile.TemporaryDirectory() as scratch:
    temp = Path(scratch)
    stub = temp / 'org/webrtc/ExternalAudioProcessingFactory.java'
    stub.parent.mkdir(parents=True)
    stub.write_text('''package org.webrtc;
import java.nio.ByteBuffer;
public class ExternalAudioProcessingFactory {
  public interface AudioProcessing {
    void initialize(int rate, int channels);
    void reset(int rate);
    void process(int bands, int frames, ByteBuffer buffer);
  }
  public void setCapturePostProcessing(AudioProcessing processing) {}
  public void setRenderPreProcessing(AudioProcessing processing) {}
}
''')
    classes = temp / 'classes'
    classes.mkdir()
    inputs = [stub, upstream / 'AudioProcessingAdapter.java', upstream / 'AudioProcessingController.java',
              *sorted((repo / 'native/android/src').rglob('*.java')),
              repo / 'tests/android/CaptureProfileProbeTest.java']
    subprocess.run(['javac', '-d', str(classes), *map(str, inputs)], check=True)
    subprocess.run(['java', '-ea', '-cp', str(classes), 'CaptureProfileProbeTest'], check=True)
