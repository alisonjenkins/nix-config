// Compile-only stub: signatures only, never packaged.
package net.minecraft.server.packs.resources;

public interface IoSupplier<T> {
    public abstract T get() throws java.io.IOException;
}
