package magicvrmemory.mixin;

import net.minecraft.core.Direction;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.state.BlockState;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.gen.Accessor;

@Mixin(Block.BlockStatePairKey.class)
public interface BlockStatePairKeyAccessor {
    @Accessor("first")
    BlockState magicvrmemory$first();

    @Accessor("second")
    BlockState magicvrmemory$second();

    @Accessor("direction")
    Direction magicvrmemory$direction();
}
