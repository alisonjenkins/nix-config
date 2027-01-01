// Compile-only stub: signatures only, never packaged.
package net.minecraft.core.component;

public record TypedDataComponent<T>(net.minecraft.core.component.DataComponentType<T> type, T value) {
    public java.lang.String toString() { throw new AssertionError(); }
    public final int hashCode() { throw new AssertionError(); }
    public final boolean equals(java.lang.Object arg0) { throw new AssertionError(); }
}
