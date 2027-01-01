package magicvrmemory.jei;

import java.util.AbstractList;
import java.util.List;
import java.util.RandomAccess;

/**
 * Immutable list that keeps each element as item, count and patch in parallel arrays, and builds the element on read.
 * Generic so the logic runs without the game; {@link ItemStacks} is the ItemStack codec.
 */
public final class LazyStackList<S, I, P> extends AbstractList<S> implements RandomAccess {
    public interface Codec<S, I, P> {
        boolean isEmpty(S stack);

        I item(S stack);

        int count(S stack);

        P patch(S stack);

        S build(I item, int count, P patch);

        S empty();

        boolean same(S rebuilt, S original);
    }

    private final Codec<S, I, P> codec;
    private final Object[] items;
    private final int[] counts;
    private final Object[] patches;

    private LazyStackList(Codec<S, I, P> codec, Object[] items, int[] counts, Object[] patches) {
        this.codec = codec;
        this.items = items;
        this.counts = counts;
        this.patches = patches;
    }

    /** Returns the original list unless every non-empty element rebuilds to a same stack. */
    public static <S, I, P> List<S> compact(List<S> stacks, Codec<S, I, P> codec) {
        int size = stacks.size();
        Object[] items = new Object[size];
        int[] counts = new int[size];
        Object[] patches = new Object[size];
        LazyStackList<S, I, P> lazy = new LazyStackList<>(codec, items, counts, patches);
        for (int i = 0; i < size; i++) {
            S stack = stacks.get(i);
            if (codec.isEmpty(stack)) {
                continue;
            }
            items[i] = codec.item(stack);
            counts[i] = codec.count(stack);
            patches[i] = codec.patch(stack);
            if (!codec.same(lazy.get(i), stack)) {
                return stacks;
            }
        }
        return lazy;
    }

    @Override
    @SuppressWarnings("unchecked")
    public S get(int index) {
        Object item = items[index];
        return item == null ? codec.empty() : codec.build((I) item, counts[index], (P) patches[index]);
    }

    @Override
    public int size() {
        return items.length;
    }

    // Stacks hash by identity and get() returns new ones, so a content hash would change on every call.
    @Override
    public boolean equals(Object other) {
        return this == other;
    }

    @Override
    public int hashCode() {
        return System.identityHashCode(this);
    }
}
