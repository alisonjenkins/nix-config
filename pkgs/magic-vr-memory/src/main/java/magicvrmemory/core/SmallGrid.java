package magicvrmemory.core;

import java.util.concurrent.atomic.AtomicReferenceArray;

/** One shared immutable object per small x, y, z. Each is made on first use; any thread may ask. */
public final class SmallGrid<T> {
    /** Makes the object for one position. */
    @FunctionalInterface
    public interface Maker<T> {
        T make(int x, int y, int z);
    }

    private final int side;
    private final Maker<T> maker;
    private final AtomicReferenceArray<T> cells;

    public SmallGrid(int side, Maker<T> maker) {
        this.side = side;
        this.maker = maker;
        this.cells = new AtomicReferenceArray<>(side * side * side);
    }

    /** A position outside the grid gets a new object every time. */
    public T at(int x, int y, int z) {
        if (x < 0 || y < 0 || z < 0 || x >= side || y >= side || z >= side) {
            return maker.make(x, y, z);
        }
        int cell = (x * side + y) * side + z;
        T known = cells.get(cell);
        if (known != null) {
            return known;
        }
        T made = maker.make(x, y, z);
        return cells.compareAndSet(cell, null, made) ? made : cells.get(cell);
    }
}
