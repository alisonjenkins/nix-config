package magicvrmemory.mixin.backpacks;

import java.util.Map;
import magicvrmemory.patch.LazyBackpackShapesPatch;
import net.minecraft.client.Minecraft;
import net.minecraft.world.level.block.state.BlockState;
import net.minecraft.world.phys.shapes.VoxelShape;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.Shadow;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;

/** The mod only calls get on shapeCache, so a map that works values out on demand can replace the full one. */
@Mixin(targets = "net.p3pp3rf1y.sophisticatedbackpacks.client.render.ClientBackpackShapeProvider", remap = false)
abstract class ClientBackpackShapesMixin {
    @Shadow(remap = false)
    private volatile Map<BlockState, VoxelShape> shapeCache;

    @Shadow(remap = false)
    private VoxelShape computeShapeFromLoadedModel(Minecraft minecraft, BlockState state) {
        throw new AssertionError();
    }

    /** At the new HashMap, which is after the mod's own check that the block renderer exists. */
    @Inject(method = "rebuildShapes", cancellable = true, require = 0, remap = false,
            at = @At(value = "NEW", target = "java/util/HashMap", remap = false))
    private void magicvrmemory$shapesOnDemand(CallbackInfo ci) {
        shapeCache = LazyBackpackShapesPatch.shapes(
                state -> computeShapeFromLoadedModel(Minecraft.getInstance(), state));
        ci.cancel();
    }
}
