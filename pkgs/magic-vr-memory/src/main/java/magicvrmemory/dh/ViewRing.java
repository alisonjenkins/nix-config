package magicvrmemory.dh;

import java.util.Queue;

/**
 * A small first-in, first-out store per thread in front of a shared queue. A linked queue creates a node for every
 * item it takes in; this only does when a thread returns more items than it takes.
 */
public final class ViewRing {
    static final int CAPACITY = 64;
    private static final ThreadLocal<ViewRing> LOCAL = ThreadLocal.withInitial(ViewRing::new);

    private final Object[] items = new Object[CAPACITY];
    private int head;
    private int size;

    private ViewRing() {
    }

    /** An item this thread returned, else one from the shared queue, else null. */
    public static Object take(Queue<?> shared) {
        ViewRing ring = LOCAL.get();
        if (ring.size == 0) {
            return shared.poll();
        }
        Object item = ring.items[ring.head];
        ring.items[ring.head] = null;
        ring.head = (ring.head + 1) % CAPACITY;
        ring.size--;
        return item;
    }

    public static <T> boolean give(Queue<T> shared, T item) {
        ViewRing ring = LOCAL.get();
        if (ring.size == CAPACITY) {
            return shared.add(item);
        }
        ring.items[(ring.head + ring.size) % CAPACITY] = item;
        ring.size++;
        return true;
    }
}
