package magicvrmemory.terrain;

import net.minecraft.world.level.levelgen.DensityFunctions;

/** Implemented by NoiseChunk: the one spline point that wraps it. */
public interface SplinePointHolder {
    DensityFunctions.Spline.Point magicvrmemory$splinePoint();
}
