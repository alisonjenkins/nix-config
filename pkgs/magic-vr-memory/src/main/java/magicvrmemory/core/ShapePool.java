package magicvrmemory.core;

import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.LongAdder;
import java.util.function.Function;
import net.minecraft.core.Direction;
import net.minecraft.world.phys.shapes.DiscreteVoxelShape;
import net.minecraft.world.phys.shapes.Shapes;
import net.minecraft.world.phys.shapes.SliceShape;
import net.minecraft.world.phys.shapes.VoxelShape;

/** One shared instance per distinct shape and face array. Thread safe. */
public final class ShapePool {
    /** Classes whose content cannot change after construction. Anything else is left alone. */
    private static final Set<String> IMMUTABLE_SHAPES = Set.of(
            "net.minecraft.world.phys.shapes.ArrayVoxelShape",
            "net.minecraft.world.phys.shapes.CubeVoxelShape",
            "net.caffeinemc.mods.lithium.common.shapes.VoxelShapeSimpleCube",
            "net.caffeinemc.mods.lithium.common.shapes.VoxelShapeAlignedCuboid",
            "net.caffeinemc.mods.lithium.common.shapes.VoxelShapeAlignedCuboidOffset");
    /** The voxel sets behind them. A mod's own, possibly mutable, set is not listed. */
    private static final Set<String> IMMUTABLE_CELLS = Set.of(
            "net.minecraft.world.phys.shapes.BitSetDiscreteVoxelShape",
            "net.caffeinemc.mods.lithium.common.shapes.CuboidVoxelSet");
    /** A slice is one cell thick; this covers a 64x64 face and bounds the cost of one comparison. */
    private static final int MAX_CELLS = 4096;
    private static final Direction.Axis[] AXES = Direction.Axis.values();

    private final Function<VoxelShape, DiscreteVoxelShape> discreteOf;
    private final Function<VoxelShape, VoxelShape> delegateOf;
    private final ConcurrentHashMap<ShapeKey, VoxelShape> shapes = new ConcurrentHashMap<>();
    private final ConcurrentHashMap<Refs, VoxelShape[]> faceArrays = new ConcurrentHashMap<>();
    private final LongAdder shapesShared = new LongAdder();
    private final LongAdder arraysShared = new LongAdder();
    private final LongAdder shapesUnreadable = new LongAdder();

    public ShapePool(Function<VoxelShape, DiscreteVoxelShape> discreteOf, Function<VoxelShape, VoxelShape> delegateOf) {
        this.discreteOf = discreteOf;
        this.delegateOf = delegateOf;
    }

    /**
     * The shared instance for a shape of immutable content, slice or not. The Shapes.empty() and Shapes.block()
     * singletons are never pooled, so no other shape becomes one of them and they keep their identity.
     */
    public VoxelShape shape(VoxelShape shape) {
        if (shape == null || shape == Shapes.empty() || shape == Shapes.block()) {
            return shape;
        }
        VoxelShape content = shape.getClass() == SliceShape.class ? delegateOf.apply(shape) : shape;
        if (!IMMUTABLE_SHAPES.contains(content.getClass().getName())
                || !IMMUTABLE_CELLS.contains(discreteOf.apply(content).getClass().getName())) {
            return shape;
        }
        DiscreteVoxelShape cells = discreteOf.apply(shape);
        long volume = 1L;
        for (Direction.Axis axis : AXES) {
            volume *= cells.getSize(axis);
        }
        if (volume > MAX_CELLS) {
            return shape;
        }
        ShapeKey key;
        try {
            key = new ShapeKey(shape, content, cells);
        } catch (IndexOutOfBoundsException unreadable) {
            // A slice cut outside its parent (index -1) has no readable cells. The game never reads them either.
            shapesUnreadable.increment();
            return shape;
        }
        VoxelShape first = shapes.putIfAbsent(key, shape);
        if (first == null || first == shape) {
            return shape;
        }
        shapesShared.increment();
        return first;
    }

    /** The shared array for these six faces. The argument is never written to. */
    public VoxelShape[] faces(VoxelShape[] faces) {
        // States built from the same parent shape hold the same elements: no need to compare cells again.
        VoxelShape[] known = faceArrays.get(new Refs(faces));
        if (known != null) {
            if (known != faces) {
                arraysShared.increment();
            }
            return known;
        }
        VoxelShape[] result = faces;
        for (int i = 0; i < faces.length; i++) {
            VoxelShape shared = shape(faces[i]);
            if (shared != faces[i]) {
                if (result == faces) {
                    result = faces.clone();
                }
                result[i] = shared;
            }
        }
        VoxelShape[] first = faceArrays.putIfAbsent(new Refs(result), result);
        if (first == null || first == faces) {
            return result;
        }
        arraysShared.increment();
        return first;
    }

    public String summary() {
        return "shared " + arraysShared.sum() + " face arrays, " + shapesShared.sum() + " shapes; kept " + faceArrays.size() + " arrays, "
                + shapes.size() + " shapes; left alone " + shapesUnreadable.sum() + " unreadable";
    }

    /** Compares content in place, so the pool stores no copy of the voxel data. */
    private final class ShapeKey {
        private final VoxelShape shape;
        private final Class<?> contentClass;
        private final Class<?> cellsClass;
        private final DiscreteVoxelShape cells;
        private final int hash;

        ShapeKey(VoxelShape shape, VoxelShape content, DiscreteVoxelShape cells) {
            this.shape = shape;
            this.contentClass = content.getClass();
            this.cellsClass = discreteOf.apply(content).getClass();
            this.cells = cells;
            int h = 31 * shape.getClass().hashCode() + contentClass.hashCode();
            for (Direction.Axis axis : AXES) {
                var coords = shape.getCoords(axis);
                for (int i = 0; i < coords.size(); i++) {
                    h = 31 * h + Double.hashCode(coords.getDouble(i));
                }
                h = 31 * h + cells.firstFull(axis);
                h = 31 * h + cells.lastFull(axis);
            }
            for (int x = 0; x < cells.getSize(Direction.Axis.X); x++) {
                for (int y = 0; y < cells.getSize(Direction.Axis.Y); y++) {
                    for (int z = 0; z < cells.getSize(Direction.Axis.Z); z++) {
                        h = 31 * h + (cells.isFull(x, y, z) ? 1 : 2);
                    }
                }
            }
            this.hash = h;
        }

        @Override
        public int hashCode() {
            return hash;
        }

        @Override
        public boolean equals(Object other) {
            if (this == other) {
                return true;
            }
            if (!(other instanceof ShapeKey key) || key.hash != hash || key.shape.getClass() != shape.getClass()
                    || key.contentClass != contentClass || key.cellsClass != cellsClass) {
                return false;
            }
            for (Direction.Axis axis : AXES) {
                var mine = shape.getCoords(axis);
                var theirs = key.shape.getCoords(axis);
                // firstFull/lastFull of a slice come from its parent's bounds, not only from its own cells.
                if (cells.getSize(axis) != key.cells.getSize(axis)
                        || cells.firstFull(axis) != key.cells.firstFull(axis)
                        || cells.lastFull(axis) != key.cells.lastFull(axis)
                        || mine.size() != theirs.size()) {
                    return false;
                }
                for (int i = 0; i < mine.size(); i++) {
                    if (Double.doubleToLongBits(mine.getDouble(i)) != Double.doubleToLongBits(theirs.getDouble(i))) {
                        return false;
                    }
                }
            }
            for (int x = 0; x < cells.getSize(Direction.Axis.X); x++) {
                for (int y = 0; y < cells.getSize(Direction.Axis.Y); y++) {
                    for (int z = 0; z < cells.getSize(Direction.Axis.Z); z++) {
                        if (cells.isFull(x, y, z) != key.cells.isFull(x, y, z)) {
                            return false;
                        }
                    }
                }
            }
            return true;
        }
    }

    private static final class Refs {
        private final Object[] refs;
        private final int hash;

        Refs(Object[] refs) {
            this.refs = refs;
            int h = 1;
            for (Object ref : refs) {
                h = 31 * h + System.identityHashCode(ref);
            }
            this.hash = h;
        }

        @Override
        public int hashCode() {
            return hash;
        }

        @Override
        public boolean equals(Object other) {
            if (!(other instanceof Refs r) || r.refs.length != refs.length) {
                return false;
            }
            for (int i = 0; i < refs.length; i++) {
                if (r.refs[i] != refs[i]) {
                    return false;
                }
            }
            return true;
        }
    }
}
