// Compile-only stub: signatures only, never packaged.
package net.minecraft.client.main;

public class GameConfig {
    public GameConfig(net.minecraft.client.main.GameConfig.UserData arg0, com.mojang.blaze3d.platform.DisplayData arg1, net.minecraft.client.main.GameConfig.FolderData arg2, net.minecraft.client.main.GameConfig.GameData arg3, net.minecraft.client.main.GameConfig.QuickPlayData arg4) { throw new AssertionError(); }
    public static class FolderData {
        public FolderData(java.io.File arg0, java.io.File arg1, java.io.File arg2, java.lang.String arg3) { throw new AssertionError(); }
    }
    public static class GameData {
        public GameData(boolean arg0, java.lang.String arg1, java.lang.String arg2, boolean arg3, boolean arg4) { throw new AssertionError(); }
    }
    public static record QuickPlayData(java.lang.String path, java.lang.String singleplayer, java.lang.String multiplayer, java.lang.String realms) {
        public final java.lang.String toString() { throw new AssertionError(); }
        public final int hashCode() { throw new AssertionError(); }
        public final boolean equals(java.lang.Object arg0) { throw new AssertionError(); }
    }
    public static class UserData {
        public UserData(net.minecraft.client.User arg0, com.mojang.authlib.properties.PropertyMap arg1, com.mojang.authlib.properties.PropertyMap arg2, java.net.Proxy arg3) { throw new AssertionError(); }
    }
}
