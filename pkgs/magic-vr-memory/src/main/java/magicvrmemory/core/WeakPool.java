package magicvrmemory.core;

import com.google.common.collect.Interner;
import com.google.common.collect.Interners;

/** One shared instance per equal value. Weak, so a value is freed once nothing else holds it. */
public final class WeakPool<T> {
    private final Interner<T> interner = Interners.newWeakInterner();

    public T intern(T value) {
        return interner.intern(value);
    }
}
