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

/** A label stacked on a label swaps the piece inside the block, which FTB Chunks never hears about. */
@Mixin(targets = "com.bocha.thaumicdecoration.block.amalgam.LabelPiece")
abstract class LabelPieceMixin {
    @Inject(method = "useItemOn", cancellable = true, at = @At(value = "INVOKE", target =
            "Lcom/bocha/amalgam/AmalgamBlockEntity;set(ILcom/bocha/amalgam/piece/AmalgamPiece;)V"))
    private void magicvrclaims$stackLabel(CallbackInfoReturnable<ItemInteractionResult> result,
            @Local(argsOnly = true) BlockPos pos, @Local(argsOnly = true) Player player) {
        if (!Claims.mayEdit(player, pos)) {
            Refusal.resend(player, pos);
            result.setReturnValue(ItemInteractionResult.FAIL);
        }
    }
}
