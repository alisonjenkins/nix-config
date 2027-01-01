// Compile-only stub: signatures only, never packaged.
package net.minecraft.server.packs;

public interface PackResources extends java.lang.AutoCloseable, net.neoforged.neoforge.common.extensions.IPackResourcesExtension {
    public static final java.lang.String METADATA_EXTENSION = ".mcmeta";
    public static final java.lang.String PACK_META = "pack.mcmeta";
    public static interface ResourceOutput extends java.util.function.BiConsumer<net.minecraft.resources.ResourceLocation, net.minecraft.server.packs.resources.IoSupplier<java.io.InputStream>> {
    }
}
