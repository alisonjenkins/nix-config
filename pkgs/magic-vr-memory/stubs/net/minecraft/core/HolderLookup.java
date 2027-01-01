// Compile-only stub: signatures only, never packaged.
package net.minecraft.core;

public interface HolderLookup<T> extends net.minecraft.core.HolderGetter<T> {
    public static interface RegistryLookup<T> extends net.minecraft.core.HolderLookup<T>, net.minecraft.core.HolderOwner<T> {
    }
    public static interface Provider extends net.neoforged.neoforge.common.extensions.IHolderLookupProviderExtension {
    }
}
