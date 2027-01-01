// Compile-only stub: signatures only, never packaged.
package net.minecraft.server.level;

public class ServerPlayer extends net.minecraft.world.entity.player.Player {
    public net.minecraft.server.network.ServerGamePacketListenerImpl connection;
    private ServerPlayer() { throw new AssertionError(); }
}
