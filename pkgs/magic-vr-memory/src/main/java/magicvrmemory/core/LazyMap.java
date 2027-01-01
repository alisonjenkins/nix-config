package magicvrmemory.core;

import java.util.AbstractMap;
import java.util.HashMap;
import java.util.Map;
import java.util.Optional;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ConcurrentMap;
import java.util.function.Consumer;
import java.util.function.Function;

/**
 * Works out a value the first time it is asked for, on any thread. A key whose work fails reads as missing.
 * For callers that only use {@link #get}: iterating shows the values worked out so far.
 */
public final class LazyMap<K, V> extends AbstractMap<K, V> {
    private final ConcurrentMap<K, Optional<V>> values = new ConcurrentHashMap<>();
    private final Function<K, V> compute;
    private final Consumer<Throwable> onFailure;

    public LazyMap(Function<K, V> compute, Consumer<Throwable> onFailure) {
        this.compute = compute;
        this.onFailure = onFailure;
    }

    @Override
    @SuppressWarnings("unchecked")
    public V get(Object key) {
        Optional<V> value = values.get(key);
        if (value == null) {
            // Not computeIfAbsent: it would block other keys while it works, and the work may ask for another one.
            value = work((K) key);
            Optional<V> earlier = values.putIfAbsent((K) key, value);
            if (earlier != null) {
                value = earlier;
            }
        }
        return value.orElse(null);
    }

    private Optional<V> work(K key) {
        try {
            return Optional.ofNullable(compute.apply(key));
        } catch (RuntimeException | LinkageError e) {
            onFailure.accept(e);
            return Optional.empty();
        }
    }

    @Override
    public Set<Map.Entry<K, V>> entrySet() {
        Map<K, V> known = new HashMap<>();
        values.forEach((key, value) -> value.ifPresent(v -> known.put(key, v)));
        return Set.copyOf(known.entrySet());
    }
}
