package magicvrmemory.mixin.terrain;

import org.spongepowered.asm.mixin.Mixin;

/** Empty on purpose: it makes the plugin see this class, and NamespaceRulePredicate does the edit. */
@Mixin(targets = "terrablender.worldgen.surface.NamespacedSurfaceRuleSource$NamespacedRule", remap = false)
abstract class NamespacedRuleHooksMixin {
}
