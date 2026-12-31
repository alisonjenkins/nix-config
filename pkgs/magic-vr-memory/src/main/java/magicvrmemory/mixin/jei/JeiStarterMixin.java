package magicvrmemory.mixin.jei;

import mezz.jei.library.startup.JeiStarter;
import org.apache.logging.log4j.LogManager;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;

/** Guava only evicts expired entries during cache activity, so startup's stacks stay until then. */
@Mixin(value = JeiStarter.class, remap = false)
abstract class JeiStarterMixin {
    @Inject(method = "start", at = @At("RETURN"), remap = false, require = 0)
    private void magicvrmemory$dropStartupStacks(CallbackInfo ci) {
        try {
            TypedItemStackAccessor.magicvrmemory$cache().invalidateAll();
        } catch (Throwable t) {
            LogManager.getLogger("magicvrmemory").warn("jeiStartCache: cache kept, accessor failed: {}", t.toString());
        }
    }
}
