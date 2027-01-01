// Compile-only stub: signatures only, never packaged.
package net.minecraft.world.level;

public enum EmptyBlockGetter implements net.minecraft.world.level.BlockGetter {
    INSTANCE;
    public int getMinBuildHeight() { throw new AssertionError(); }
    public int getHeight() { throw new AssertionError(); }
}
