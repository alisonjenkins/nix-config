// Compile-only stub: signatures only, never packaged.
package net.minecraft.world.item;

public final class ItemStack implements net.minecraft.core.component.DataComponentHolder, net.neoforged.neoforge.common.MutableDataComponentHolder, net.neoforged.neoforge.common.extensions.IItemStackExtension {
    public static final net.minecraft.world.item.ItemStack EMPTY = null;
    public net.minecraft.core.component.DataComponentMap getComponents() { throw new AssertionError(); }
    public net.minecraft.core.component.DataComponentPatch getComponentsPatch() { throw new AssertionError(); }
    public ItemStack(net.minecraft.core.Holder<net.minecraft.world.item.Item> arg0, int arg1, net.minecraft.core.component.DataComponentPatch arg2) { throw new AssertionError(); }
    public boolean isEmpty() { throw new AssertionError(); }
    public net.minecraft.world.item.Item getItem() { throw new AssertionError(); }
    public net.minecraft.core.Holder<net.minecraft.world.item.Item> getItemHolder() { throw new AssertionError(); }
    public static boolean matches(net.minecraft.world.item.ItemStack arg0, net.minecraft.world.item.ItemStack arg1) { throw new AssertionError(); }
    public <T> T set(net.minecraft.core.component.DataComponentType<? super T> arg0, T arg1) { throw new AssertionError(); }
    public <T> T remove(net.minecraft.core.component.DataComponentType<? extends T> arg0) { throw new AssertionError(); }
    public void applyComponents(net.minecraft.core.component.DataComponentPatch arg0) { throw new AssertionError(); }
    public void applyComponents(net.minecraft.core.component.DataComponentMap arg0) { throw new AssertionError(); }
    public int getCount() { throw new AssertionError(); }
    public boolean is(net.minecraft.tags.TagKey<net.minecraft.world.item.Item> arg0) { throw new AssertionError(); }
}
