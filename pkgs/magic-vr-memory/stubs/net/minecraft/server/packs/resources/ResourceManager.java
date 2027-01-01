// Compile-only stub: signatures only, never packaged.
package net.minecraft.server.packs.resources;

public interface ResourceManager extends net.minecraft.server.packs.resources.ResourceProvider {
    java.util.Map<net.minecraft.resources.ResourceLocation, net.minecraft.server.packs.resources.Resource> listResources(java.lang.String arg0, java.util.function.Predicate<net.minecraft.resources.ResourceLocation> arg1);
}
