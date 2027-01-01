package magicvrmemory.test;

import java.util.Iterator;
import net.minecraft.core.Direction;

/** A walk that discards next()'s value, so its shape is not the one the swap expects. */
public final class WalkOdd {
    public static long walk(int seed) {
        Iterator<Direction> it = FakePlane.HORIZONTAL.iterator();
        long acc = seed;
        while (it.hasNext()) {
            it.next();
            acc++;
        }
        return acc;
    }
}
