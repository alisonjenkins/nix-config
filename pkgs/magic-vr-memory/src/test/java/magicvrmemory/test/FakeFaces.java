package magicvrmemory.test;

import net.minecraft.core.Direction;

/** Stands in for HorizontalFaces: the same array FakePlane walks. */
public final class FakeFaces {
    public static Direction[] get() {
        return FakePlane.FACES;
    }
}
