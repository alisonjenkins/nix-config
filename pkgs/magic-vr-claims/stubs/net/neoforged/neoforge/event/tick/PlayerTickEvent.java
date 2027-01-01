// Compile-only stub: signatures only, never packaged.
package net.neoforged.neoforge.event.tick;

public abstract class PlayerTickEvent {
    public static class Post {
        private Post() { throw new AssertionError(); }
        public net.minecraft.world.entity.player.Player getEntity() { throw new AssertionError(); }
    }
}
