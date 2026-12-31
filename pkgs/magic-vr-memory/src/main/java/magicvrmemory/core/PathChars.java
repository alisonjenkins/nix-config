package magicvrmemory.core;

/** The characters that plain Minecraft allows in a resource path. */
public final class PathChars {
    private PathChars() {
    }

    public static boolean vanillaAllows(char c) {
        return c >= 'a' && c <= 'z' || c >= '0' && c <= '9' || c == '_' || c == '-' || c == '/' || c == '.';
    }
}
