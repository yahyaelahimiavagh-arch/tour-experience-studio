import com.cloudwebrtc.webrtc.audio.AudioProcessingController;
import org.tourexperience.studio.CaptureProfileProbe;
import org.tourexperience.studio.DirectorCaptureProbeSession;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;

public final class CaptureProfileProbeTest {
  public static void main(String[] args) {
    AudioProcessingController controller = new AudioProcessingController();
    try {
      DirectorCaptureProbeSession.attach(controller, false);
      throw new AssertionError("Unauthorized attachment accepted");
    } catch (IllegalStateException expected) { }
    DirectorCaptureProbeSession session = DirectorCaptureProbeSession.attach(controller, true);
    ByteBuffer buffer = ByteBuffer.allocateDirect(1920).order(ByteOrder.LITTLE_ENDIAN);
    buffer.putInt(0, 0x12345678);
    buffer.position(4);
    controller.capturePostProcessing.initialize(48000, 1);
    controller.renderPreProcessing.process(1, 480, buffer);
    assert session.snapshot().framesSeen == 0;
    controller.capturePostProcessing.process(3, 480, buffer);
    CaptureProfileProbe.Profile result = session.snapshot();
    assert result.initialized && result.rateHz == 48000 && result.channels == 1;
    assert result.bands == 3 && result.frames == 480;
    assert result.direct && !result.readOnly && result.littleEndian;
    assert result.remainingBytes == 1916 && result.framesSeen == 1;
    assert buffer.position() == 4 && buffer.getInt(0) == 0x12345678;
    controller.capturePostProcessing.reset(16000);
    assert session.snapshot().rateHz == 16000 && session.snapshot().framesSeen == 0;
    controller.capturePostProcessing.process(1, 160, buffer.asReadOnlyBuffer());
    assert session.snapshot().readOnly;
    session.close();
    session.close();
    assert session.snapshot() == null;
    System.out.println("Read-only capture probe tests passed (host callback only)");
  }
}
