package magicvrclaims.mixin;

import com.llamalad7.mixinextras.injector.wrapoperation.Operation;
import com.llamalad7.mixinextras.injector.wrapoperation.WrapOperation;
import com.thaumaturgictinkerer.device.RemotePlacerBlockEntity;
import magicvrclaims.claim.Claims;
import net.minecraft.core.BlockPos;
import net.minecraft.world.InteractionResult;
import net.minecraft.world.item.BlockItem;
import net.minecraft.world.item.context.BlockPlaceContext;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;

/**
 * The placer only uses up its block when the placement succeeds, so a refusal keeps the block in it.
 * Only the spot itself is checked, so the far half of a bed can still cross the edge of a claim.
 */
@Mixin(RemotePlacerBlockEntity.class)
abstract class RemotePlacerBlockEntityMixin {
    @WrapOperation(method = "place", at = @At(value = "INVOKE", target =
            "Lnet/minecraft/world/item/BlockItem;place(Lnet/minecraft/world/item/context/BlockPlaceContext;)"
                    + "Lnet/minecraft/world/InteractionResult;"))
    private InteractionResult magicvrclaims$place(BlockItem item, BlockPlaceContext context,
            Operation<InteractionResult> original) {
        BlockPos here = ((RemotePlacerBlockEntity) (Object) this).getBlockPos();
        return Claims.mayAffect(context.getLevel(), here, context.getClickedPos())
                ? original.call(item, context) : InteractionResult.FAIL;
    }
}
