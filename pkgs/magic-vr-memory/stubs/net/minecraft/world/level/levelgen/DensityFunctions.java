// Compile-only stub: signatures only, never packaged.
package net.minecraft.world.level.levelgen;
public final class DensityFunctions {
    private DensityFunctions() { throw new AssertionError(); }
    public static record Spline(net.minecraft.util.CubicSpline<net.minecraft.world.level.levelgen.DensityFunctions.Spline.Point, net.minecraft.world.level.levelgen.DensityFunctions.Spline.Coordinate> spline) implements net.minecraft.world.level.levelgen.DensityFunction {
        public static record Coordinate(net.minecraft.core.Holder<net.minecraft.world.level.levelgen.DensityFunction> function) implements net.minecraft.util.ToFloatFunction<net.minecraft.world.level.levelgen.DensityFunctions.Spline.Point> {
            public java.lang.String toString() { throw new AssertionError(); }
        }
        public static record Point(net.minecraft.world.level.levelgen.DensityFunction.FunctionContext context) {
        }
    }
}
