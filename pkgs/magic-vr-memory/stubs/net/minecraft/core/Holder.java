// Compile-only stub: signatures only, never packaged.
package net.minecraft.core;

public interface Holder<T> extends net.neoforged.neoforge.common.extensions.IHolderExtension<T> {
    public static enum Kind {
        REFERENCE, DIRECT;
    }
    public static class Reference<T> implements net.minecraft.core.Holder<T> {
        protected Reference(net.minecraft.core.Holder.Reference.Type arg0, net.minecraft.core.HolderOwner<T> arg1, net.minecraft.resources.ResourceKey<T> arg2, T arg3) { throw new AssertionError(); }
        public T value() { throw new AssertionError(); }
        public boolean is(net.minecraft.resources.ResourceLocation arg0) { throw new AssertionError(); }
        public boolean is(net.minecraft.resources.ResourceKey<T> arg0) { throw new AssertionError(); }
        public boolean is(net.minecraft.tags.TagKey<T> arg0) { throw new AssertionError(); }
        public boolean is(net.minecraft.core.Holder<T> arg0) { throw new AssertionError(); }
        public boolean is(java.util.function.Predicate<net.minecraft.resources.ResourceKey<T>> arg0) { throw new AssertionError(); }
        public boolean canSerializeIn(net.minecraft.core.HolderOwner<T> arg0) { throw new AssertionError(); }
        public com.mojang.datafixers.util.Either<net.minecraft.resources.ResourceKey<T>, T> unwrap() { throw new AssertionError(); }
        public java.util.Optional<net.minecraft.resources.ResourceKey<T>> unwrapKey() { throw new AssertionError(); }
        public net.minecraft.core.Holder.Kind kind() { throw new AssertionError(); }
        public boolean isBound() { throw new AssertionError(); }
        public java.util.stream.Stream<net.minecraft.tags.TagKey<T>> tags() { throw new AssertionError(); }
        protected static enum Type {
            STAND_ALONE, INTRUSIVE;
        }
    }
}
