package magicvrmemory.mixin.ftb;

import org.spongepowered.asm.mixin.Mixin;

/** Empty on purpose: it makes the plugin see this class, and MapGridSwap does the edit. */
@Mixin(targets = "dev.ftb.mods.ftbchunks.client.map.RenderMapImageTask", remap = false)
abstract class RenderMapImageTaskMixin {
}
