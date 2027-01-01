// Compile-only stub: signatures only, never packaged.
package net.minecraft.world.level.block.entity;

public abstract class BlockEntity extends net.neoforged.neoforge.attachment.AttachmentHolder {
    public net.minecraft.world.level.Level getLevel() { throw new AssertionError(); }
    public net.minecraft.core.BlockPos getBlockPos() { throw new AssertionError(); }
    public net.minecraft.world.level.block.state.BlockState getBlockState() { throw new AssertionError(); }
}
