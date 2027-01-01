// Compile-only stub: signatures only, never packaged.
package net.minecraft.world.phys.shapes;

public abstract class DiscreteVoxelShape {
    protected DiscreteVoxelShape(int arg0, int arg1, int arg2) { throw new AssertionError(); }
    public abstract boolean isFull(int arg0, int arg1, int arg2);
    public abstract int firstFull(net.minecraft.core.Direction.Axis arg0);
    public abstract int lastFull(net.minecraft.core.Direction.Axis arg0);
    public int getSize(net.minecraft.core.Direction.Axis arg0) { throw new AssertionError(); }
}
