package magicvrclaims.mixin;

import com.llamalad7.mixinextras.injector.wrapoperation.Operation;
import com.llamalad7.mixinextras.injector.wrapoperation.WrapOperation;
import com.llamalad7.mixinextras.sugar.Cancellable;
import com.llamalad7.mixinextras.sugar.Local;
import com.thaumaturgictinkerer.kami.DimensionHop;
import com.thaumaturgictinkerer.kami.DimensionalCutterItem;
import java.util.Set;
import magicvrclaims.claim.Claims;
import net.minecraft.core.BlockPos;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.entity.Entity;
import net.minecraft.world.entity.LivingEntity;
import net.minecraft.world.level.Explosion;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.Blocks;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.Shadow;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;

/** The blast is the cut's first effect, so stopping there leaves the portal, its frame and the phials as they were. */
@Mixin(DimensionalCutterItem.class)
abstract class DimensionalCutterItemMixin {
    @Shadow
    private static Set<BlockPos> connected(ServerLevel level, BlockPos start, Block portal) {
        throw new AssertionError();
    }

    @Shadow
    private static Set<BlockPos> frame(ServerLevel level, Set<BlockPos> sheet, DimensionHop.Kind kind) {
        throw new AssertionError();
    }

    @WrapOperation(method = "releaseUsing", at = @At(value = "INVOKE", target =
            "Lnet/minecraft/server/level/ServerLevel;explode(Lnet/minecraft/world/entity/Entity;DDDF"
                    + "Lnet/minecraft/world/level/Level$ExplosionInteraction;)Lnet/minecraft/world/level/Explosion;"))
    private Explosion magicvrclaims$checkWholePortal(ServerLevel level, Entity source, double x, double y, double z,
            float radius, Level.ExplosionInteraction interaction, Operation<Explosion> original,
            @Local(argsOnly = true) LivingEntity user, @Cancellable CallbackInfo ci) {
        BlockPos hit = BlockPos.containing(x, y, z);
        boolean nether = level.getBlockState(hit).is(Blocks.NETHER_PORTAL);
        Set<BlockPos> sheet = connected(level, hit, nether ? Blocks.NETHER_PORTAL : Blocks.END_PORTAL);
        Set<BlockPos> frame = frame(level, sheet, nether ? DimensionHop.Kind.NETHER : DimensionHop.Kind.END);
        if (magicvrclaims$mayEditAll(user, sheet) && magicvrclaims$mayEditAll(user, frame)) {
            return original.call(level, source, x, y, z, radius, interaction);
        }
        ci.cancel();
        return null;
    }

    private static boolean magicvrclaims$mayEditAll(LivingEntity user, Set<BlockPos> blocks) {
        return blocks.stream().allMatch(pos -> Claims.mayEdit(user, pos));
    }
}
