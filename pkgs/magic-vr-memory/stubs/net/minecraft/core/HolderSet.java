// Compile-only stub: signatures only, never packaged.
package net.minecraft.core;

public interface HolderSet<T> extends java.lang.Iterable<net.minecraft.core.Holder<T>>, net.neoforged.neoforge.common.extensions.IHolderSetExtension<T> {
    public static abstract class ListBacked<T> implements net.minecraft.core.HolderSet<T> {
        public ListBacked() { throw new AssertionError(); }
        public int size() { throw new AssertionError(); }
        public java.util.Iterator<net.minecraft.core.Holder<T>> iterator() { throw new AssertionError(); }
        public java.util.stream.Stream<net.minecraft.core.Holder<T>> stream() { throw new AssertionError(); }
        public java.util.Optional<net.minecraft.core.Holder<T>> getRandomElement(net.minecraft.util.RandomSource arg0) { throw new AssertionError(); }
        public net.minecraft.core.Holder<T> get(int arg0) { throw new AssertionError(); }
    }
    public static class Named<T> extends net.minecraft.core.HolderSet.ListBacked<T> {
        Named(net.minecraft.core.HolderOwner<T> arg0, net.minecraft.tags.TagKey<T> arg1) { super(); throw new AssertionError(); }
        protected java.util.List<net.minecraft.core.Holder<T>> contents() { throw new AssertionError(); }
        public com.mojang.datafixers.util.Either<net.minecraft.tags.TagKey<T>, java.util.List<net.minecraft.core.Holder<T>>> unwrap() { throw new AssertionError(); }
        public java.util.Optional<net.minecraft.tags.TagKey<T>> unwrapKey() { throw new AssertionError(); }
        public boolean contains(net.minecraft.core.Holder<T> arg0) { throw new AssertionError(); }
        public boolean canSerializeIn(net.minecraft.core.HolderOwner<T> arg0) { throw new AssertionError(); }
    }
}
