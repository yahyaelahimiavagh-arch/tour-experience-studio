package org.tourexperience.studio.program;

import java.util.Arrays;

/** Host JNI only. No Android capture/playback and no phone output claim. */
public final class NativeProgramTest {
  private static void require(boolean condition) {
    if (!condition) throw new AssertionError("Program JNI contract failed");
  }
  public static void main(String[] args) {
    require(NativeProgram.AVAILABLE);
    long handle = NativeProgram.create();
    require(handle != 0);
    try {
      short[] mic = new short[480], deck = new short[480], out = new short[480];
      Arrays.fill(deck, (short) 6000);
      require(NativeProgram.prepare(handle, 1));
      require(NativeProgram.freeBlocks(handle, 1) == 50);
      require(!NativeProgram.push(handle, 1, new short[479]));
      for (int i = 0; i < 40; i++) require(NativeProgram.push(handle, 1, deck));
      require(NativeProgram.freeBlocks(handle, 1) == 10);
      require(NativeProgram.render(handle, mic, out) && out[479] == 0);
      require(!NativeProgram.commit(handle, 1, new float[]{Float.NaN, 1, 1, 1, 1}, true, false, false, 100));
      require(NativeProgram.commit(handle, 1, new float[]{1, .7f, 1, 1, .22f}, true, false, false, 100));
      for (int i = 0; i < 35; i++) require(NativeProgram.render(handle, mic, out));
      require(out[479] > 4000);
      Arrays.fill(mic, (short)4000);
      NativeProgram.cancel(handle, 2);
      require(NativeProgram.freeBlocks(handle, 1) == -1);
      require(!NativeProgram.push(handle, 1, deck));
      require(!NativeProgram.commit(handle, 1, new float[]{1, 1, 1, 1, 1}, true, false, false, 0));
      require(NativeProgram.render(handle, mic, out));
      require(out[479] > 3900 && out[479] < 4100);
      require(!NativeProgram.render(handle, mic, new short[479]));
    } finally { NativeProgram.destroy(handle); }
    System.out.println("PASS: real host JNI PCM program bridge, exact frame sizes, queue, mix, cancel.");
  }
}
