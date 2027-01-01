package magicvrmemory.jei;

import net.minecraft.core.Holder;
import net.minecraft.core.component.DataComponentPatch;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;

/** ItemStack codec for {@link LazyStackList}. The patch is pooled, so equal patches are one object. */
public final class ItemStacks implements LazyStackList.Codec<ItemStack, Holder<Item>, DataComponentPatch> {
    public static final ItemStacks INSTANCE = new ItemStacks();

    private ItemStacks() {
    }

    @Override
    public boolean isEmpty(ItemStack stack) {
        return stack.isEmpty();
    }

    @Override
    public Holder<Item> item(ItemStack stack) {
        return stack.getItemHolder();
    }

    @Override
    public int count(ItemStack stack) {
        return stack.getCount();
    }

    @Override
    public DataComponentPatch patch(ItemStack stack) {
        return PatchPool.intern(stack.getComponentsPatch());
    }

    @Override
    public ItemStack build(Holder<Item> item, int count, DataComponentPatch patch) {
        return new ItemStack(item, count, patch);
    }

    @Override
    public ItemStack empty() {
        return ItemStack.EMPTY;
    }

    @Override
    public boolean same(ItemStack rebuilt, ItemStack original) {
        return ItemStack.matches(original, rebuilt);
    }
}
