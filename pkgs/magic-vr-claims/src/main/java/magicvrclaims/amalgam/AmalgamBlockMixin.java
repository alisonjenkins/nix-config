package magicvrclaims.amalgam;

import com.llamalad7.mixinextras.sugar.Local;
import magicvrclaims.claim.Claims;
import magicvrclaims.claim.Refusal;
import net.minecraft.core.BlockPos;
import net.minecraft.world.InteractionResult;
import net.minecraft.world.ItemInteractionResult;
import net.minecraft.world.entity.player.Player;
import net.neoforged.neoforge.event.entity.player.UseItemOnBlockEvent;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfoReturnable;

/** A piece joins or leaves an existing amalgam without a block being placed, so FTB Chunks can't stop or undo it. */
@Mixin(targets = "com.bocha.amalgam.AmalgamBlock")
abstract class AmalgamBlockMixin {
    /** The first add is for an existing amalgam. The second follows a real block placement. */
    @Inject(method = "placePiece", cancellable = true, at = @At(value = "INVOKE", ordinal = 0, target =
            "Lcom/bocha/amalgam/AmalgamBlockEntity;add(Lcom/bocha/amalgam/piece/AmalgamPiece;)V"))
    private void magicvrclaims$addPiece(CallbackInfoReturnable<InteractionResult> result, @Local Player player,
            @Local BlockPos pos) {
        if (!Claims.mayEdit(player, pos)) {
            Refusal.resend(player, pos);
            result.setReturnValue(InteractionResult.FAIL);
        }
    }

    @Inject(method = "onUseItemOnBlock", cancellable = true, at = @At(value = "INVOKE", target =
            "Lcom/bocha/amalgam/AmalgamBlock;takeOff(Lnet/minecraft/world/level/Level;Lnet/minecraft/core/BlockPos;"
                    + "Lcom/bocha/amalgam/AmalgamBlockEntity;I)Lcom/bocha/amalgam/AmalgamBlock$Taken;"))
    private static void magicvrclaims$takePiece(CallbackInfo callback,
            @Local(argsOnly = true) UseItemOnBlockEvent event) {
        if (!Claims.mayEdit(event.getPlayer(), event.getPos())) {
            Refusal.resend(event.getPlayer(), event.getPos());
            event.cancelWithResult(ItemInteractionResult.FAIL);
            callback.cancel();
        }
    }
}
