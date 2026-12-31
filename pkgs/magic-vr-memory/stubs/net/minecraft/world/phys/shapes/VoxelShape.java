// Compile-only stub: signatures only, never packaged.
package net.minecraft.world.phys.shapes;

public abstract class VoxelShape {
    protected VoxelShape(net.minecraft.world.phys.shapes.DiscreteVoxelShape arg0) { throw new AssertionError(); }
    public boolean isEmpty() { throw new AssertionError(); }
    public abstract it.unimi.dsi.fastutil.doubles.DoubleList getCoords(net.minecraft.core.Direction.Axis arg0);
}
