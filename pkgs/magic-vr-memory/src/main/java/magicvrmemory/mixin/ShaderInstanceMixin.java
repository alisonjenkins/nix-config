package magicvrmemory.mixin;

import com.llamalad7.mixinextras.injector.ModifyExpressionValue;
import com.mojang.blaze3d.systems.RenderSystem;
import magicvrmemory.core.SamplerNames;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.Shadow;
import org.spongepowered.asm.mixin.injection.At;

/**
 * Minecraft builds every sampler name again for each draw. Vivecraft raises the same loop bound at the
 * default priority of 1000. The mixin applied first runs last here, so 500 makes this see Vivecraft's bound.
 */
@Mixin(targets = "net.minecraft.client.renderer.ShaderInstance", priority = 500)
abstract class ShaderInstanceMixin {
    private static final int SKIP_VANILLA_LOOP = 0;

    @Shadow
    public abstract void setSampler(String name, Object texture);

    @ModifyExpressionValue(method = "setDefaultUniforms", at = @At(value = "CONSTANT", args = "intValue=12"), require = 0)
    private int magicvrmemory$setSamplers(int count) {
        String[] names = SamplerNames.atLeast(count);
        for (int i = 0; i < count; i++) {
            this.setSampler(names[i], RenderSystem.getShaderTexture(i));
        }
        return SKIP_VANILLA_LOOP;
    }
}
