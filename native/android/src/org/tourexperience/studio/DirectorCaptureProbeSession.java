package org.tourexperience.studio;

import com.cloudwebrtc.webrtc.audio.AudioProcessingController;

/** Control-thread only, future runner must own one instance per session.
 * Attach after factory creation and BEFORE the authorized capture starts.
 * Deliberately never attaches render processing or changes voice samples.
 */
public final class DirectorCaptureProbeSession implements AutoCloseable {
  private final AudioProcessingController controller;
  private final CaptureProfileProbe probe = new CaptureProfileProbe();
  private boolean closed;

  private DirectorCaptureProbeSession(AudioProcessingController controller) {
    this.controller = controller;
    controller.capturePostProcessing.addProcessor(probe);
  }

  public static DirectorCaptureProbeSession attach(
      AudioProcessingController controller, boolean directorExplicitlyEnabled) {
    if (!directorExplicitlyEnabled || controller == null) {
      throw new IllegalStateException("Authorized director capture required");
    }
    return new DirectorCaptureProbeSession(controller);
  }

  public CaptureProfileProbe.Profile snapshot() {
    return closed ? null : probe.snapshot();
  }

  @Override public void close() {
    if (!closed) {
      controller.capturePostProcessing.removeProcessor(probe);
      closed = true;
    }
  }
}
