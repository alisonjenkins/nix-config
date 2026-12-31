// Compile-only stub: signatures only, never packaged.
package net.minecraft.tags;

public record TagKey<T>(net.minecraft.resources.ResourceKey<? extends net.minecraft.core.Registry<T>> registry, net.minecraft.resources.ResourceLocation location) {
    public java.lang.String toString() { throw new AssertionError(); }
    public final int hashCode() { throw new AssertionError(); }
    public final boolean equals(java.lang.Object arg0) { throw new AssertionError(); }
}
