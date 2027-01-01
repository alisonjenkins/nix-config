// Compile-only stub: signatures only, never packaged.
package net.minecraft.server;

public abstract class MinecraftServer extends net.minecraft.util.thread.ReentrantBlockableEventLoop<net.minecraft.server.TickTask> implements net.minecraft.server.ServerInfo, net.minecraft.world.level.chunk.storage.ChunkIOErrorReporter, net.minecraft.commands.CommandSource, java.lang.AutoCloseable {
    private MinecraftServer() { super((java.lang.String) null); throw new AssertionError(); }
    public net.minecraft.core.RegistryAccess.Frozen registryAccess() { throw new AssertionError(); }
}
