// Compile-only stub: signatures only, never packaged.
package net.minecraft.world.level.levelgen;
public interface DensityFunction {
    public static interface FunctionContext {
        public abstract int blockX();
        public abstract int blockY();
        public abstract int blockZ();
    }
}
