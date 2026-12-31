package magicvrmemory.core;

/** The hash of a chunk position, without the array and boxed numbers that Objects.hash creates. */
public final class ChunkPosHash {
    private ChunkPosHash() {
    }

    /** Equal to {@code Objects.hash(x, z)}, so hash maps keep their order. */
    public static int of(int x, int z) {
        return 31 * (31 + x) + z;
    }
}
