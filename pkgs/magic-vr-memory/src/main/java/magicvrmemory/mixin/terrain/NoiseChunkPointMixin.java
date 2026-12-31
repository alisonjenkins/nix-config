package magicvrmemory.mixin.terrain;

import magicvrmemory.terrain.SplinePointHolder;
import net.minecraft.world.level.levelgen.DensityFunction;
import net.minecraft.world.level.levelgen.DensityFunctions;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.Unique;

/** The wrapper only holds the chunk and cannot change, so one per chunk serves every spline. */
@Mixin(targets = "net.minecraft.world.level.levelgen.NoiseChunk", remap = false)
abstract class NoiseChunkPointMixin implements SplinePointHolder {
    @Unique
    private DensityFunctions.Spline.Point magicvrmemory$point;

    @Override
    public DensityFunctions.Spline.Point magicvrmemory$splinePoint() {
        DensityFunctions.Spline.Point point = magicvrmemory$point;
        if (point == null) {
            point = new DensityFunctions.Spline.Point((DensityFunction.FunctionContext) (Object) this);
            magicvrmemory$point = point;
        }
        return point;
    }
}
