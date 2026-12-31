// Compile-only stub: signatures only, never packaged.
package net.minecraft.core.component;

public interface DataComponentMap extends java.lang.Iterable<net.minecraft.core.component.TypedDataComponent<?>> {
    public abstract <T> T get(net.minecraft.core.component.DataComponentType<? extends T> arg0);
    public abstract java.util.Set<net.minecraft.core.component.DataComponentType<?>> keySet();
}
