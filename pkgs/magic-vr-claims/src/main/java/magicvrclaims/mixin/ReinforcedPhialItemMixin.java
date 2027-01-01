package magicvrclaims.mixin;

import com.thaumaturgictinkerer.kami.DimensionHop;
import com.thaumaturgictinkerer.kami.ReinforcedPhialItem;
import magicvrclaims.claim.Claims;
import net.minecraft.core.BlockPos;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.InteractionResult;
import net.minecraft.world.entity.player.Player;
import net.minecraft.world.item.context.UseOnContext;
import org.spongepowered.asm.mixin.Final;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.Shadow;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfoReturnable;

/** Checks where the rift opens: clicking a block beside a claim can put it on the other side of the border. */
@Mixin(ReinforcedPhialItem.class)
abstract class ReinforcedPhialItemMixin {
    @Shadow
    @Final
    private DimensionHop.Kind kind;

    @Inject(method = "useOn", at = @At("HEAD"), cancellable = true)
    private void magicvrclaims$checkPlace(UseOnContext context, CallbackInfoReturnable<InteractionResult> cir) {
        Player player = context.getPlayer();
        if (kind == null || player == null || !(context.getLevel() instanceof ServerLevel level)) {
            return;
        }
        BlockPos clicked = context.getClickedPos();
        boolean cutsBlock = level.getBlockState(clicked).is(ReinforcedPhialItem.CUTTABLE);
        if (!Claims.mayEdit(player, cutsBlock ? clicked : clicked.relative(context.getClickedFace()))) {
            cir.setReturnValue(InteractionResult.FAIL);
        }
    }
}
