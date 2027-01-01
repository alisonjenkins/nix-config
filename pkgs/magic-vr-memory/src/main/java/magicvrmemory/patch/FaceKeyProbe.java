package magicvrmemory.patch;

import it.unimi.dsi.fastutil.objects.Object2ByteLinkedOpenHashMap;
import magicvrmemory.mixin.BlockStatePairKeyAccessor;
import net.minecraft.core.Direction;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.state.BlockState;

/**
 * Looks up a {@link Block.BlockStatePairKey} without creating one. fastutil calls equals on the
 * object it is given, so the probe can stand in for the key. The probe must never be stored.
 */
public final class FaceKeyProbe {
    /** Reads the private fields of a stored key. */
    public interface Reader {
        boolean matches(Object stored, BlockState first, BlockState second, Direction direction);
    }

    private static final ThreadLocal<FaceKeyProbe> PROBE =
            ThreadLocal.withInitial(() -> new FaceKeyProbe(FaceKeyProbe::matchesStored));

    private final Reader reader;
    private BlockState first;
    private BlockState second;
    private Direction direction;

    public FaceKeyProbe(Reader reader) {
        this.reader = reader;
    }

    /** Same result and same reordering as getAndMoveToFirst with a new key. */
    public static byte getAndMoveToFirst(Object2ByteLinkedOpenHashMap<Block.BlockStatePairKey> map,
            BlockState first, BlockState second, Direction direction) {
        return PROBE.get().find(map, first, second, direction);
    }

    @SuppressWarnings({"unchecked", "rawtypes"})
    public byte find(Object2ByteLinkedOpenHashMap<Block.BlockStatePairKey> map,
            BlockState first, BlockState second, Direction direction) {
        this.first = first;
        this.second = second;
        this.direction = direction;
        return ((Object2ByteLinkedOpenHashMap) map).getAndMoveToFirst(this);
    }

    private static boolean matchesStored(Object stored, BlockState first, BlockState second, Direction direction) {
        return stored instanceof BlockStatePairKeyAccessor key
                && key.magicvrmemory$first() == first
                && key.magicvrmemory$second() == second
                && key.magicvrmemory$direction() == direction;
    }

    @Override
    public boolean equals(Object stored) {
        return this.reader.matches(stored, this.first, this.second, this.direction);
    }

    /** Must stay equal to the hash of BlockStatePairKey. */
    @Override
    public int hashCode() {
        int hash = this.first.hashCode();
        hash = 31 * hash + this.second.hashCode();
        return 31 * hash + this.direction.hashCode();
    }
}
