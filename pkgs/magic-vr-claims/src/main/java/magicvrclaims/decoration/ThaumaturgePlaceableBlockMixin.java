package magicvrclaims.decoration;

import com.llamalad7.mixinextras.sugar.Local;
import magicvrclaims.claim.Claims;
import magicvrclaims.claim.Refusal;
import net.minecraft.core.BlockPos;
import net.minecraft.world.ItemInteractionResult;
import net.minecraft.world.entity.player.Player;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfoReturnable;

/** Picking a plate, brace or filter up by hand removes it without a break event for FTB Chunks. */
@Mixin(targets = "com.bocha.thaumicdecoration.block.ThaumaturgePlaceableBlock")
abstract class ThaumaturgePlaceableBlockMixin {
    @Inject(method = "pickUp", cancellable = true, at = @At("HEAD"))
    private void magicvrclaims$pickUp(CallbackInfoReturnable<ItemInteractionResult> result,
            @Local(argsOnly = true) BlockPos pos, @Local(argsOnly = true) Player player) {
        if (!Claims.mayEdit(player, pos)) {
            Refusal.resend(player, pos);
            result.setReturnValue(ItemInteractionResult.FAIL);
        }
    }
}
