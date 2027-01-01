// Compile-only stub: signatures only, never packaged.
package net.minecraft.world.phys.shapes;

public abstract class VoxelShape {
    protected VoxelShape(net.minecraft.world.phys.shapes.DiscreteVoxelShape arg0) { throw new AssertionError(); }
    public java.util.List toAabbs() { throw new AssertionError(); }
    public boolean isEmpty() { throw new AssertionError(); }
    public net.minecraft.world.phys.shapes.VoxelShape getFaceShape(net.minecraft.core.Direction arg0) { throw new AssertionError(); }
    public abstract it.unimi.dsi.fastutil.doubles.DoubleList getCoords(net.minecraft.core.Direction.Axis arg0);
}
