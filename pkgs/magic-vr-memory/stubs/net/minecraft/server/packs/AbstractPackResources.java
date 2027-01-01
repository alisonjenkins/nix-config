// Compile-only stub: signatures only, never packaged.
package net.minecraft.server.packs;

public abstract class AbstractPackResources implements net.minecraft.server.packs.PackResources {
    protected AbstractPackResources(net.minecraft.server.packs.PackLocationInfo arg0) { throw new AssertionError(); }
    public <T> T getMetadataSection(net.minecraft.server.packs.metadata.MetadataSectionSerializer<T> arg0) throws java.io.IOException { throw new AssertionError(); }
    public net.minecraft.server.packs.PackLocationInfo location() { throw new AssertionError(); }
}
