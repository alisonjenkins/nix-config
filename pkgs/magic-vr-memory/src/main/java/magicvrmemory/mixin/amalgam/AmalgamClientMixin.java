package magicvrmemory.mixin.amalgam;

import com.llamalad7.mixinextras.injector.wrapoperation.Operation;
import com.llamalad7.mixinextras.injector.wrapoperation.WrapOperation;
import java.util.Map;
import java.util.function.BiConsumer;
import magicvrmemory.patch.AmalgamModelsPatch;
import net.minecraft.client.resources.model.ModelResourceLocation;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;

/** Replaces the walk over every model in the game with a lookup of the models Amalgam Lib registered. */
@Mixin(targets = "com.bocha.amalgam.client.AmalgamClient", remap = false)
abstract class AmalgamClientMixin {
    @WrapOperation(method = "wrapModels", require = 0, remap = false,
            at = @At(value = "INVOKE", remap = false,
                    target = "Ljava/util/Map;forEach(Ljava/util/function/BiConsumer;)V"))
    private static void magicvrmemory$collectOwnModels(Map<ModelResourceLocation, Object> models,
            BiConsumer<ModelResourceLocation, Object> action, Operation<Void> original) {
        if (!AmalgamModelsPatch.collect(models, action)) {
            original.call(models, action);
        }
    }
}
