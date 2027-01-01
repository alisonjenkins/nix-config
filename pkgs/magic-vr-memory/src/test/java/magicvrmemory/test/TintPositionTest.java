package magicvrmemory.test;

import com.seibel.distanthorizons.core.pos.blockPos.DhBlockPos;
import com.seibel.distanthorizons.core.pos.blockPos.DhBlockPosMutable;
import java.util.Random;
import magicvrmemory.dh.TintPositions;

/** The reused positions against the ones Distant Horizons creates. */
public final class TintPositionTest {
    public static void main(String[] args) throws InterruptedException {
        Random random = new Random(3);
        for (int i = 0; i < 10_000; i++) {
            DhBlockPos source = new DhBlockPos(random.nextInt(), random.nextInt(), random.nextInt());
            DhBlockPosMutable lookup = TintPositions.forLookup(source);
            int x = random.nextInt();
            DhBlockPosMutable getter = TintPositions.forGetter(x, -x, 7);
            require(same(lookup, new DhBlockPosMutable(source)), "lookup position, also after a nested tint");
            require(same(getter, new DhBlockPosMutable(x, -x, 7)), "getter position");
        }
        DhBlockPosMutable here = TintPositions.forGetter(1, 2, 3);
        Thread other = new Thread(() -> TintPositions.forGetter(4, 5, 6));
        other.start();
        other.join();
        require(same(here, new DhBlockPosMutable(1, 2, 3)), "another thread does not share it");
        System.out.println("TintPositionTest passed");
    }

    private static boolean same(DhBlockPos a, DhBlockPos b) {
        return a.getX() == b.getX() && a.getY() == b.getY() && a.getZ() == b.getZ();
    }

    private static void require(boolean condition, String what) {
        if (!condition) {
            throw new AssertionError(what);
        }
    }
}
