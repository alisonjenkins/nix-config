package magicvrmemory.dh;

import com.seibel.distanthorizons.core.pos.blockPos.DhBlockPos;
import com.seibel.distanthorizons.core.pos.blockPos.DhBlockPosMutable;

/** The positions one thread hands to Distant Horizons' tint lookup, which reads them and keeps no reference. */
public final class TintPositions {
    private static final ThreadLocal<TintPositions> LOCAL = ThreadLocal.withInitial(TintPositions::new);

    // Two, because the colour lookup can ask the tint getter for a tint while its own position is in use.
    private final DhBlockPosMutable lookup = new DhBlockPosMutable();
    private final DhBlockPosMutable getter = new DhBlockPosMutable();

    private TintPositions() {
    }

    public static DhBlockPosMutable forLookup(DhBlockPos position) {
        return set(LOCAL.get().lookup, position.getX(), position.getY(), position.getZ());
    }

    public static DhBlockPosMutable forGetter(int x, int y, int z) {
        return set(LOCAL.get().getter, x, y, z);
    }

    private static DhBlockPosMutable set(DhBlockPosMutable position, int x, int y, int z) {
        position.setX(x);
        position.setY(y);
        position.setZ(z);
        return position;
    }
}
