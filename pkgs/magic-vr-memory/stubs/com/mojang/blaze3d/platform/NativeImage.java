// Compile-only stub: signatures only, never packaged.
package com.mojang.blaze3d.platform;

public final class NativeImage implements java.lang.AutoCloseable {
    public NativeImage(int arg0, int arg1, boolean arg2) { throw new AssertionError(); }
    public void close() { throw new AssertionError(); }
    public int getWidth() { throw new AssertionError(); }
    public int getHeight() { throw new AssertionError(); }
    public com.mojang.blaze3d.platform.NativeImage.Format format() { throw new AssertionError(); }
    public static enum Format {
        RGBA, RGB, LUMINANCE_ALPHA, LUMINANCE;
        public int components() { throw new AssertionError(); }
    }
}
