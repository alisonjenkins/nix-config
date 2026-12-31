// Compile-only stub: signatures only, never packaged.
package net.minecraft.core;

public enum Direction implements net.minecraft.util.StringRepresentable {
    DOWN, UP, NORTH, SOUTH, WEST, EAST;
    public net.minecraft.core.Direction getOpposite() { throw new AssertionError(); }
    public java.lang.String getSerializedName() { throw new AssertionError(); }
    public static enum Axis implements net.minecraft.util.StringRepresentable, java.util.function.Predicate<net.minecraft.core.Direction> {
        X { public int choose(int arg0, int arg1, int arg2) { throw new AssertionError(); } public double choose(double arg0, double arg1, double arg2) { throw new AssertionError(); } }, Y { public int choose(int arg0, int arg1, int arg2) { throw new AssertionError(); } public double choose(double arg0, double arg1, double arg2) { throw new AssertionError(); } }, Z { public int choose(int arg0, int arg1, int arg2) { throw new AssertionError(); } public double choose(double arg0, double arg1, double arg2) { throw new AssertionError(); } };
        public boolean test(net.minecraft.core.Direction arg0) { throw new AssertionError(); }
        public java.lang.String getSerializedName() { throw new AssertionError(); }
        public abstract int choose(int arg0, int arg1, int arg2);
        public abstract double choose(double arg0, double arg1, double arg2);
    }
    public static enum Plane implements java.lang.Iterable<net.minecraft.core.Direction>, java.util.function.Predicate<net.minecraft.core.Direction> {
        HORIZONTAL, VERTICAL;
        public boolean test(net.minecraft.core.Direction arg0) { throw new AssertionError(); }
        public java.util.Iterator<net.minecraft.core.Direction> iterator() { throw new AssertionError(); }
    }
}
