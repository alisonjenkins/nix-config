package magicvrmemory.test;

import java.lang.reflect.Field;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.Callable;
import java.util.concurrent.Executors;
import java.util.function.Function;
import magicvrmemory.core.ShapePool;
import net.minecraft.core.Direction;
import net.minecraft.world.phys.shapes.BooleanOp;
import net.minecraft.world.phys.shapes.DiscreteVoxelShape;
import net.minecraft.world.phys.shapes.Shapes;
import net.minecraft.world.phys.shapes.SliceShape;
import net.minecraft.world.phys.shapes.VoxelShape;

/** Runs the pool on real vanilla shapes, without the game. */
public final class ShapePoolTest {
    private static int failures;

    public static void main(String[] args) throws Exception {
        mergesEqualSlicesFromSeparateParents();
        keepsDifferentSlicesApart();
        keepsSlicesWithDifferentParentBoundsApart();
        keepsSingletonsAndUnknownShapes();
        leavesSlicesOutsideTheirParentAlone();
        sharesFaceArraysWithoutWritingToTheInput();
        keepsBlankedFaceApart();
        returnsOneInstanceUnderThreads();
        if (args.length > 0) {
            benchmark();
        }
        System.out.println(failures == 0 ? "all passed" : failures + " failed");
        System.exit(failures == 0 ? 0 : 1);
    }

    private static ShapePool pool() {
        return new ShapePool(field(VoxelShape.class, "shape", DiscreteVoxelShape.class),
                field(SliceShape.class, "delegate", VoxelShape.class));
    }

    private static <T> Function<VoxelShape, T> field(Class<?> owner, String name, Class<T> type) {
        try {
            Field f = owner.getDeclaredField(name);
            f.setAccessible(true);
            return shape -> {
                try {
                    return type.cast(f.get(shape));
                } catch (IllegalAccessException e) {
                    throw new AssertionError(e);
                }
            };
        } catch (NoSuchFieldException e) {
            throw new AssertionError(e);
        }
    }

    private static VoxelShape slab() {
        return Shapes.box(0, 0, 0, 1, 0.5, 1);
    }

    /** Short of a full block on every axis, so all six faces are slices. */
    private static VoxelShape corner() {
        return Shapes.box(0, 0, 0, 0.5, 0.5, 0.5);
    }

    private static void mergesEqualSlicesFromSeparateParents() {
        ShapePool pool = pool();
        VoxelShape a = slab().getFaceShape(Direction.UP);
        VoxelShape b = slab().getFaceShape(Direction.UP);
        check("parents give distinct slices", a != b && a.getClass() == SliceShape.class);
        check("equal slices merge", pool.shape(a) == a && pool.shape(b) == a);
        check("second pass changes nothing", pool.shape(a) == a);
    }

    private static void keepsDifferentSlicesApart() {
        ShapePool pool = pool();
        VoxelShape west = Shapes.box(0, 0, 0, 0.5, 0.5, 1).getFaceShape(Direction.DOWN);
        VoxelShape east = Shapes.box(0.5, 0, 0, 1, 0.5, 1).getFaceShape(Direction.DOWN);
        VoxelShape narrow = Shapes.box(0, 0, 0, 0.25, 0.5, 1).getFaceShape(Direction.DOWN);
        pool.shape(west);
        check("fixtures are slices", west.getClass() == SliceShape.class && east.getClass() == SliceShape.class);
        check("different cells stay", pool.shape(east) == east);
        check("different coordinates stay", pool.shape(narrow) == narrow);
    }

    private static void keepsSlicesWithDifferentParentBoundsApart() {
        ShapePool pool = pool();
        VoxelShape low = Shapes.box(0, 0, 0, 0.5, 0.5, 0.5);
        VoxelShape far = Shapes.box(0.5, 0.5, 0.5, 1, 1, 1);
        VoxelShape both = Shapes.joinUnoptimized(low, far, BooleanOp.OR);
        VoxelShape alone = Shapes.joinUnoptimized(low, far, BooleanOp.ONLY_FIRST);
        VoxelShape a = both.getFaceShape(Direction.WEST);
        VoxelShape b = alone.getFaceShape(Direction.WEST);
        check("fixture: same boxes, different bounds",
                a.toAabbs().equals(b.toAabbs()) && a.max(Direction.Axis.Y) != b.max(Direction.Axis.Y));
        pool.shape(a);
        check("different parent bounds stay", pool.shape(b) == b);
    }

    private static void keepsSingletonsAndUnknownShapes() throws Exception {
        ShapePool pool = pool();
        check("empty untouched", pool.shape(Shapes.empty()) == Shapes.empty());
        check("block untouched", pool.shape(Shapes.block()) == Shapes.block());
        VoxelShape first = slab();
        check("equal parent shapes merge", pool.shape(first) == first && pool.shape(slab()) == first);
        var solid = new net.minecraft.world.phys.shapes.BitSetDiscreteVoxelShape(1, 1, 1);
        solid.fill(0, 0, 0);
        var make = net.minecraft.world.phys.shapes.CubeVoxelShape.class.getDeclaredConstructor(
                DiscreteVoxelShape.class);
        make.setAccessible(true);
        VoxelShape cube = (VoxelShape) make.newInstance(solid);
        check("a second full cube never becomes the block singleton", pool.shape(cube) == cube
                && cube != Shapes.block() && pool.shape(Shapes.block()) == Shapes.block());
        DiscreteVoxelShape unlisted = new DiscreteVoxelShape(1, 1, 1) {
            @Override
            public boolean isFull(int x, int y, int z) {
                return true;
            }

            @Override
            public void fill(int x, int y, int z) {
            }

            @Override
            public int firstFull(Direction.Axis axis) {
                return 0;
            }

            @Override
            public int lastFull(Direction.Axis axis) {
                return 1;
            }
        };
        var constructor = net.minecraft.world.phys.shapes.CubeVoxelShape.class.getDeclaredConstructor(
                DiscreteVoxelShape.class);
        constructor.setAccessible(true);
        VoxelShape a = ((VoxelShape) constructor.newInstance(unlisted)).getFaceShape(Direction.UP);
        VoxelShape b = ((VoxelShape) constructor.newInstance(unlisted)).getFaceShape(Direction.UP);
        check("unlisted voxel set left alone", pool.shape(a) == a && pool.shape(b) == b);
    }

    private static VoxelShape[] facesOf(VoxelShape shape) {
        VoxelShape[] faces = new VoxelShape[6];
        for (Direction d : Direction.values()) {
            faces[d.ordinal()] = shape.getFaceShape(d);
        }
        return faces;
    }

    private static void leavesSlicesOutsideTheirParentAlone() {
        VoxelShape inner = Shapes.or(Shapes.box(0.25, 0, 0.25, 0.75, 0.5, 0.75), Shapes.box(0.375, 0.5, 0.375, 0.625, 1, 0.625));
        ShapePool pool = pool();
        for (Direction.Axis axis : Direction.Axis.values()) {
            VoxelShape outside = new SliceShape(inner, axis, -1);
            check("slice at -1 on " + axis + " is returned unchanged", pool.shape(outside) == outside);
            VoxelShape[] faces = {outside, null, null, null, null, null};
            check("array holding it is accepted on " + axis, pool.faces(faces)[0] == outside);
        }
    }

    private static void sharesFaceArraysWithoutWritingToTheInput() {
        ShapePool pool = pool();
        VoxelShape[] a = facesOf(Shapes.box(0, 0, 0, 0.5, 0.5, 1));
        VoxelShape[] b = facesOf(Shapes.box(0, 0, 0, 0.5, 0.5, 1));
        VoxelShape[] before = b.clone();
        VoxelShape[] first = pool.faces(a);
        check("equal face arrays merge", pool.faces(b) == first);
        check("input not written", java.util.Arrays.equals(b, before));
        check("second pass stable", pool.faces(first) == first);
    }

    private static void keepsBlankedFaceApart() {
        ShapePool pool = pool();
        VoxelShape[] a = facesOf(corner());
        VoxelShape[] b = facesOf(corner());
        b[Direction.NORTH.ordinal()] = Shapes.empty();
        VoxelShape[] first = pool.faces(a);
        VoxelShape[] second = pool.faces(b);
        check("blanked face not merged", second != first && second[Direction.NORTH.ordinal()] == Shapes.empty());
    }

    private static void returnsOneInstanceUnderThreads() throws Exception {
        ShapePool pool = pool();
        List<Callable<VoxelShape[]>> jobs = new ArrayList<>();
        for (int i = 0; i < 2000; i++) {
            VoxelShape[] faces = facesOf(slab());
            jobs.add(() -> pool.faces(faces));
        }
        var executor = Executors.newFixedThreadPool(2);
        try {
            VoxelShape[] expected = null;
            boolean same = true;
            for (var result : executor.invokeAll(jobs)) {
                expected = expected == null ? result.get() : expected;
                same &= expected == result.get();
            }
            check("one instance across threads", same);
        } finally {
            executor.shutdown();
        }
    }

    /** 700k arrays: the pack's state count, with 8 states per parent shape or one parent each. */
    private static void benchmark() {
        for (int statesPerParent : new int[] {8, 1}) {
            VoxelShape[][] input = new VoxelShape[700_000][];
            VoxelShape parent = null;
            for (int i = 0; i < input.length; i++) {
                if (i % statesPerParent == 0) {
                    int n = i / statesPerParent % 512;
                    parent = Shapes.box(0, 0, 0, (1 + n % 8) / 16.0, (1 + n / 8 % 8) / 16.0, (1 + n / 64) / 16.0);
                }
                input[i] = facesOf(parent);
            }
            ShapePool pool = pool();
            long start = System.nanoTime();
            for (VoxelShape[] faces : input) {
                pool.faces(faces);
            }
            System.out.println("bench " + statesPerParent + " states per parent: "
                    + (System.nanoTime() - start) / 1_000_000 + " ms; " + pool.summary());
        }
    }

    private static void check(String name, boolean ok) {
        if (!ok) {
            failures++;
            System.out.println("FAIL " + name);
        }
    }
}
