package magicvrmemory.mixin;

import magicvrmemory.patch.StartupPatches;
import net.minecraft.client.gui.screens.TitleScreen;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;

/** Title screen reached: runs the once-only patches (mixinTrees, scanData, the spriteMips summary). */
@Mixin(TitleScreen.class)
abstract class TitleScreenMixin {
    @Inject(method = "init", at = @At("HEAD"), require = 0)
    private void magicvrmemory$onTitleScreen(CallbackInfo ci) {
        try {
            StartupPatches.onTitleScreen();
        } catch (Throwable t) {
            org.apache.logging.log4j.LogManager.getLogger("magicvrmemory")
                    .error("title screen hook failed, game continues: {}", t.toString(), t);
        }
    }
}
