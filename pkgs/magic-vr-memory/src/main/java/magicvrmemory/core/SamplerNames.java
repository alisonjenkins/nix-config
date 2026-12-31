package magicvrmemory.core;

/** The names Sampler0, Sampler1 and so on, each built once. Render thread only. */
public final class SamplerNames {
    private static final int VANILLA_COUNT = 12;
    private static String[] names = build(VANILLA_COUNT);

    private SamplerNames() {
    }

    /** An array with at least {@code count} names. Callers must not change it. */
    public static String[] atLeast(int count) {
        if (names.length < count) {
            names = build(count);
        }
        return names;
    }

    private static String[] build(int count) {
        String[] built = new String[count];
        for (int i = 0; i < count; i++) {
            built[i] = "Sampler" + i;
        }
        return built;
    }
}
