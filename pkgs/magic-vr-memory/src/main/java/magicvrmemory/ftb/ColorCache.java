package magicvrmemory.ftb;

/**
 * The colours one thread used last, by packed value. A slot holds one colour, so a new one replaces the old one and
 * the cache never grows.
 */
public final class ColorCache<C> {
    static final int SLOT_BITS = 12;
    private static final int SPREAD = 0x9E3779B9;
    // Not in the mixin: Color4I creates colours in its own static setup, before a field added there is set.
    private static final ThreadLocal<ColorCache<?>> LOCAL = ThreadLocal.withInitial(ColorCache::new);

    private final int[] keys = new int[1 << SLOT_BITS];
    private final Object[] colors = new Object[1 << SLOT_BITS];

    @SuppressWarnings("unchecked")
    public static <C> ColorCache<C> ofThisThread() {
        return (ColorCache<C>) LOCAL.get();
    }

    /** The colour stored for this value, or null. */
    @SuppressWarnings("unchecked")
    public C get(int packed) {
        int slot = slot(packed);
        return this.keys[slot] == packed ? (C) this.colors[slot] : null;
    }

    public C put(int packed, C color) {
        int slot = slot(packed);
        this.keys[slot] = packed;
        this.colors[slot] = color;
        return color;
    }

    /** Each part must be 0 to 255. */
    public static int pack(int red, int green, int blue, int alpha) {
        return alpha << 24 | red << 16 | green << 8 | blue;
    }

    static int slot(int packed) {
        return packed * SPREAD >>> Integer.SIZE - SLOT_BITS;
    }
}
