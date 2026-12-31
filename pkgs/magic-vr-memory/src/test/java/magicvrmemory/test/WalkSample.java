package magicvrmemory.test;

import net.minecraft.core.Direction;

/** Two walks, written the way javac writes the game's own walks. */
public final class WalkSample {
    public static long walk(int seed) {
        long acc = seed;
        for (Direction face : FakePlane.HORIZONTAL) {
            acc = acc * 31 + face.ordinal();
            if (acc % 5 == seed % 5) {
                break;
            }
        }
        for (Direction face : FakePlane.HORIZONTAL) {
            acc = acc * 7 - face.ordinal();
        }
        return acc;
    }
}
