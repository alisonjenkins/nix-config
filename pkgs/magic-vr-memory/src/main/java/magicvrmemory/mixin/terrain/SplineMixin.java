package magicvrmemory.mixin.terrain;

import magicvrmemory.terrain.SplinePointHolder;
import net.minecraft.world.level.levelgen.DensityFunction;
import net.minecraft.world.level.levelgen.DensityFunctions;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Redirect;

/** World generation wraps the same chunk in a new object for every spline at every position. */
@Mixin(value = DensityFunctions.Spline.class, remap = false)
abstract class SplineMixin {
    @Redirect(method = "compute", at = @At(value = "NEW", target =
            "(Lnet/minecraft/world/level/levelgen/DensityFunction$FunctionContext;)"
                    + "Lnet/minecraft/world/level/levelgen/DensityFunctions$Spline$Point;"), require = 0)
    private DensityFunctions.Spline.Point magicvrmemory$reuse(DensityFunction.FunctionContext context) {
        return context instanceof SplinePointHolder holder
                ? holder.magicvrmemory$splinePoint()
                : new DensityFunctions.Spline.Point(context);
    }
}
