// Compile-only stub: signatures only, never packaged.
package net.minecraft.world.item;

public class Item implements net.minecraft.world.flag.FeatureElement, net.minecraft.world.level.ItemLike, net.neoforged.neoforge.common.extensions.IItemExtension {
    public static final int DEFAULT_MAX_STACK_SIZE = 64;
    public static final int ABSOLUTE_MAX_STACK_SIZE = 99;
    public static final int MAX_BAR_WIDTH = 13;
    public Item(net.minecraft.world.item.Item.Properties arg0) { throw new AssertionError(); }
    public net.minecraft.world.item.Item asItem() { throw new AssertionError(); }
    public boolean isRepairable(net.minecraft.world.item.ItemStack arg0) { throw new AssertionError(); }
    public net.minecraft.world.flag.FeatureFlagSet requiredFeatures() { throw new AssertionError(); }
    public static class Properties implements net.neoforged.neoforge.common.extensions.IItemPropertiesExtensions {
        public Properties() { throw new AssertionError(); }
    }
    public static interface TooltipContext {
    }
}
