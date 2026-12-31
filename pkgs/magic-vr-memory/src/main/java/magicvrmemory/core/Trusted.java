package magicvrmemory.core;

import java.lang.invoke.MethodHandles;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import sun.misc.Unsafe;

/**
 * Reads, calls and writes private members of classes in modules that are not opened to mods.
 * sponge-mixin is such a module in game, so setAccessible is refused there.
 */
@SuppressWarnings({"removal", "deprecation"})
public final class Trusted {
    private static final Unsafe UNSAFE;
    private static final MethodHandles.Lookup LOOKUP;

    static {
        try {
            Field unsafe = Unsafe.class.getDeclaredField("theUnsafe");
            unsafe.setAccessible(true);
            UNSAFE = (Unsafe) unsafe.get(null);
            Field lookup = MethodHandles.Lookup.class.getDeclaredField("IMPL_LOOKUP");
            LOOKUP = (MethodHandles.Lookup) UNSAFE.getObject(
                    UNSAFE.staticFieldBase(lookup), UNSAFE.staticFieldOffset(lookup));
        } catch (ReflectiveOperationException e) {
            throw new ExceptionInInitializerError(e);
        }
    }

    private Trusted() {
    }

    public static Object readStatic(Class<?> owner, String name) throws ReflectiveOperationException {
        return call(() -> LOOKUP.unreflectGetter(owner.getDeclaredField(name)).invoke());
    }

    public static Object read(Class<?> owner, String name, Object target) throws ReflectiveOperationException {
        return call(() -> LOOKUP.unreflectGetter(owner.getDeclaredField(name)).invoke(target));
    }

    /** Calls a no-argument method; target is ignored for a static one. */
    public static Object invoke(Class<?> owner, String name, Object target) throws ReflectiveOperationException {
        Method method = owner.getDeclaredMethod(name);
        return Modifier.isStatic(method.getModifiers())
                ? call(() -> LOOKUP.unreflect(method).invoke())
                : call(() -> LOOKUP.unreflect(method).invoke(target));
    }

    /** Writes an object field even when it is final. Refuses a wrong type, which Unsafe would not. */
    public static void write(Class<?> owner, String name, Object target, Object value)
            throws ReflectiveOperationException {
        Field field = owner.getDeclaredField(name);
        if (Modifier.isStatic(field.getModifiers()) || field.getType().isPrimitive()
                || !owner.isInstance(target) || !field.getType().isInstance(value)) {
            throw new NoSuchFieldException("cannot write " + owner.getName() + "." + name);
        }
        UNSAFE.putObjectVolatile(target, UNSAFE.objectFieldOffset(field), value);
    }

    private interface Call {
        Object run() throws Throwable;
    }

    private static Object call(Call call) throws ReflectiveOperationException {
        try {
            return call.run();
        } catch (ReflectiveOperationException | RuntimeException | Error e) {
            throw e;
        } catch (Throwable t) {
            throw new ReflectiveOperationException(t);
        }
    }
}
