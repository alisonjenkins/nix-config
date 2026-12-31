package magicvrmemory.mixin;

import java.lang.invoke.MethodHandles;
import magicvrmemory.patch.BlockStateShapesPatch;
import net.minecraft.world.level.block.state.BlockBehaviour;
import org.spongepowered.asm.mixin.Dynamic;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;

/** Priority above 1000: applied after MoreCulling has added its method. */
@Mixin(value = BlockBehaviour.BlockStateBase.class, priority = 1500)
abstract class BlockStateShapesMixin {
    @Dynamic("added by MoreCulling's BlockStateBase_cullShapeMixin")
    @Inject(method = "moreculling$initShapeCache()V", at = @At("RETURN"), require = 0, remap = false)
    private void magicvrmemory$shareCullingShapes(CallbackInfo ci) {
        BlockStateShapesPatch.afterCullingShapes(
                (BlockBehaviour.BlockStateBase) (Object) this, MethodHandles.lookup());
    }
}
