package org.tourexperience.studio.program;

/** Native handles belong to the Capture object; every JNI call serialized
 * under its lock, never on an untyped WebRTC capture buffer. */
final class NativeProgram {
  static final boolean AVAILABLE;
  static {
    boolean loaded;
    try { System.loadLibrary("tes_program_audio"); loaded = true; }
    catch (LinkageError error) { loaded = false; }
    AVAILABLE = loaded;
  }
  static native long create();
  static native void destroy(long handle);
  static native boolean prepare(long handle, long generation);
  static native int freeBlocks(long handle, long generation);
  static native boolean push(long handle, long generation, short[] pcm);
  static native boolean commit(long handle, long generation, float[] gains, boolean ducking,
      boolean micMuted, boolean soundtrackMuted, int fadeMs);
  static native void cancel(long handle, long generation);
  static native boolean render(long handle, short[] mic, short[] output);
  private NativeProgram() {}
}
