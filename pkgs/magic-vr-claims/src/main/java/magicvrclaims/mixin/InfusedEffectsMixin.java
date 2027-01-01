package magicvrclaims.mixin;

import com.llamalad7.mixinextras.injector.wrapoperation.Operation;
import com.llamalad7.mixinextras.injector.wrapoperation.WrapOperation;
import com.thaumaturgictinkerer.crops.InfusedEffects;
import magicvrclaims.claim.Claims;
import net.minecraft.core.BlockPos;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.tags.FluidTags;
import net.minecraft.world.level.material.FluidState;
import net.minecraft.world.level.material.Fluids;
import net.neoforged.neoforge.event.tick.PlayerTickEvent;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;

/**
 * Hides protected lava from the Aqua effect. Refusing only the block change would leave its particles
 * playing on every tick. Only lava is asked about, because FTB Chunks shows the player a warning when it refuses.
 */
@Mixin(InfusedEffects.class)
abstract class InfusedEffectsMixin {
    @WrapOperation(method = "onPlayerTick", at = @At(value = "INVOKE", target =
            "Lnet/minecraft/server/level/ServerLevel;getFluidState(Lnet/minecraft/core/BlockPos;)"
                    + "Lnet/minecraft/world/level/material/FluidState;"))
    private static FluidState magicvrclaims$hideProtected(ServerLevel level, BlockPos pos, Operation<FluidState> original,
            PlayerTickEvent.Post event) {
        FluidState fluid = original.call(level, pos);
        return !fluid.is(FluidTags.LAVA) || Claims.mayEdit(event.getEntity(), pos) ? fluid : Fluids.EMPTY.defaultFluidState();
    }
}
