// Compile-only stub: signatures only, never packaged.
package net.minecraft.client;

public class Minecraft extends net.minecraft.util.thread.ReentrantBlockableEventLoop<java.lang.Runnable> implements com.mojang.blaze3d.platform.WindowEventHandler, net.neoforged.neoforge.client.extensions.IMinecraftExtension {
    private static final int MAX_TICKS_PER_UPDATE = 10;
    public static final java.lang.String UPDATE_DRIVERS_ADVICE = "Please make sure you have up-to-date drivers (see aka.ms/mcdriver for instructions).";
    public Minecraft(net.minecraft.client.main.GameConfig arg0) { super((java.lang.String) null); throw new AssertionError(); }
    public static net.minecraft.client.Minecraft getInstance() { throw new AssertionError(); }
    public net.minecraft.server.packs.resources.ResourceManager getResourceManager() { throw new AssertionError(); }
    public void close() { throw new AssertionError(); }
    public void resizeDisplay() { throw new AssertionError(); }
    public void cursorEntered() { throw new AssertionError(); }
    protected java.lang.Thread getRunningThread() { throw new AssertionError(); }
    protected java.lang.Runnable wrapRunnable(java.lang.Runnable arg0) { throw new AssertionError(); }
    protected boolean shouldRun(java.lang.Runnable arg0) { throw new AssertionError(); }
    public void setWindowActive(boolean arg0) { throw new AssertionError(); }
}
