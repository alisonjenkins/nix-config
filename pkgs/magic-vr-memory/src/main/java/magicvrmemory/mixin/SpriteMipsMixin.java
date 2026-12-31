package magicvrmemory.mixin;

import java.util.List;
import magicvrmemory.patch.SpriteMipsPatch;
import net.minecraft.client.renderer.texture.SpriteContents;
import net.minecraft.client.renderer.texture.TextureAtlas;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.Shadow;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;

@Mixin(TextureAtlas.class)
abstract class SpriteMipsMixin {
    @Shadow
    private List<SpriteContents> sprites;

    @Inject(method = "upload", at = @At("TAIL"), require = 0)
    private void magicvrmemory$afterUpload(CallbackInfo ci) {
        try {
            SpriteMipsPatch.afterUpload(this.sprites);
        } catch (Throwable t) {
            org.apache.logging.log4j.LogManager.getLogger("magicvrmemory")
                    .warn("spriteMips: hook failed, atlas left unchanged: {}", t.toString());
        }
    }
}
