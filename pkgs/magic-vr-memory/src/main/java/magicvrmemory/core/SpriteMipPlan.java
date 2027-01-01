package magicvrmemory.core;

import java.util.ArrayList;
import java.util.Collections;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Set;

/** Decides which mip levels of a sprite can be closed. Level 0 is never closed. */
public final class SpriteMipPlan {
    private SpriteMipPlan() {
    }

    /**
     * Indices (ascending, all >= 1) of levels to close.
     * Empty for non-plain sprite classes, animated sprites, and sprites with one level.
     * An entry that is null, is level 0 itself, or is the same object as an earlier entry is not returned.
     */
    public static List<Integer> levelsToClose(boolean plainSpriteContents, boolean animated, Object[] levels) {
        List<Integer> out = new ArrayList<>();
        if (!plainSpriteContents || animated || levels == null || levels.length < 2 || levels[0] == null) {
            return out;
        }
        Set<Object> seen = Collections.newSetFromMap(new IdentityHashMap<>());
        seen.add(levels[0]);
        for (int i = 1; i < levels.length; i++) {
            Object level = levels[i];
            if (level != null && seen.add(level)) {
                out.add(i);
            }
        }
        return out;
    }

    /** Pixel bytes of one uncompressed level: width * height * components. */
    public static long bytesOf(int width, int height, int components) {
        return (long) width * height * components;
    }
}
