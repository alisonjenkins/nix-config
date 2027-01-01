package magicvrmemory.terrain;

import java.util.ArrayList;
import java.util.Iterator;
import java.util.List;
import net.minecraft.core.Direction;

/** The horizontal directions, in the order Direction.Plane.HORIZONTAL walks them. Callers only read it. */
public final class HorizontalFaces {
    private static final Direction[] FACES = copy(Direction.Plane.HORIZONTAL.iterator());

    private HorizontalFaces() {
    }

    public static Direction[] get() {
        return FACES;
    }

    private static Direction[] copy(Iterator<Direction> walk) {
        List<Direction> faces = new ArrayList<>();
        while (walk.hasNext()) {
            faces.add(walk.next());
        }
        return faces.toArray(new Direction[0]);
    }
}
