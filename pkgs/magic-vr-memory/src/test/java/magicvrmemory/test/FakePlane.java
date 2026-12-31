package magicvrmemory.test;

import java.util.Arrays;
import java.util.Iterator;
import net.minecraft.core.Direction;

/** Stands in for Direction.Plane in this test: the same walk, over faces that run without the game. */
public final class FakePlane implements Iterable<Direction> {
    static final Direction[] FACES = {Direction.NORTH, Direction.SOUTH, Direction.WEST, Direction.EAST};
    public static final FakePlane HORIZONTAL = new FakePlane();

    @Override
    public Iterator<Direction> iterator() {
        return Arrays.asList(FACES).iterator();
    }
}
