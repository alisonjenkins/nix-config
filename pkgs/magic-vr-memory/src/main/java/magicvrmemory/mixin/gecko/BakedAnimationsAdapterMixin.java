package magicvrmemory.mixin.gecko;

import com.google.gson.JsonDeserializationContext;
import com.google.gson.JsonElement;
import com.llamalad7.mixinextras.injector.ModifyReturnValue;
import java.lang.reflect.Type;
import magicvrmemory.gecko.AnimationDeduper;
import org.apache.logging.log4j.LogManager;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import software.bernie.geckolib.loading.json.typeadapter.BakedAnimationsAdapter;
import software.bernie.geckolib.loading.object.BakedAnimations;

@Mixin(value = BakedAnimationsAdapter.class, remap = false)
abstract class BakedAnimationsAdapterMixin {
    // Full descriptor: skips the synthetic bridge that returns Object.
    @ModifyReturnValue(
            method = "deserialize(Lcom/google/gson/JsonElement;Ljava/lang/reflect/Type;Lcom/google/gson/JsonDeserializationContext;)Lsoftware/bernie/geckolib/loading/object/BakedAnimations;",
            at = @At("RETURN"), remap = false, require = 0)
    private BakedAnimations magicvrmemory$dedup(BakedAnimations baked, JsonElement json, Type type,
                                                JsonDeserializationContext context) {
        try {
            AnimationDeduper.dedup(baked);
        } catch (Throwable t) {
            LogManager.getLogger("magicvrmemory").warn("geckoDedup: file kept as loaded: {}", t.toString());
        }
        return baked;
    }
}
