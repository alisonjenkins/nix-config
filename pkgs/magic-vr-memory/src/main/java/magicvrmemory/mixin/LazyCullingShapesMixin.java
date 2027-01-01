package magicvrmemory.mixin;

import com.llamalad7.mixinextras.injector.ModifyExpressionValue;
import java.lang.invoke.MethodHandles;
import magicvrmemory.patch.LazyCullingShapesPatch;
import net.minecraft.world.level.block.state.BlockBehaviour;
import net.minecraft.world.phys.shapes.VoxelShape;
import org.objectweb.asm.Opcodes;
import org.spongepowered.asm.mixin.Dynamic;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;

/** Priority above 1000: applied after MoreCulling has added its members. */
@Mixin(value = BlockBehaviour.BlockStateBase.class, priority = 1500)
abstract class LazyCullingShapesMixin {
    @Dynamic("added by MoreCulling's BlockStateBase_cullShapeMixin")
    @Inject(method = "moreculling$initShapeCache()V", at = @At("HEAD"), cancellable = true, require = 0, remap = false)
    private void magicvrmemory$deferCullingShapes(CallbackInfo ci) {
        if (LazyCullingShapesPatch.defer((BlockBehaviour.BlockStateBase) (Object) this, MethodHandles.lookup())) {
            ci.cancel();
        }
    }

    @Dynamic("added by MoreCulling's BlockStateBase_cullShapeMixin")
    @ModifyExpressionValue(method = "moreculling$getFaceCullingShape", require = 0, remap = false,
            at = @At(value = "FIELD", opcode = Opcodes.GETFIELD, remap = false,
                    target = "Lnet/minecraft/world/level/block/state/BlockBehaviour$BlockStateBase;"
                            + "moreculling$cullingShapesByFace:[Lnet/minecraft/world/phys/shapes/VoxelShape;"))
    private VoxelShape[] magicvrmemory$resolveCullingShapes(VoxelShape[] faces) {
        return faces != null && faces.length == LazyCullingShapesPatch.PENDING_LENGTH
                ? LazyCullingShapesPatch.resolve((BlockBehaviour.BlockStateBase) (Object) this, faces)
                : faces;
    }
}
