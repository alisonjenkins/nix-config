// Compile-only stub: signatures only, never packaged.
package net.minecraft.world.level.block;

public class Block extends net.minecraft.world.level.block.state.BlockBehaviour implements net.minecraft.world.level.ItemLike, net.neoforged.neoforge.common.extensions.IBlockExtension {
    public static final net.minecraft.core.IdMapper<net.minecraft.world.level.block.state.BlockState> BLOCK_STATE_REGISTRY = null;
    public static final int UPDATE_NEIGHBORS = 1;
    public static final int UPDATE_CLIENTS = 2;
    public static final int UPDATE_INVISIBLE = 4;
    public static final int UPDATE_IMMEDIATE = 8;
    public static final int UPDATE_KNOWN_SHAPE = 16;
    public static final int UPDATE_SUPPRESS_DROPS = 32;
    public static final int UPDATE_MOVE_BY_PISTON = 64;
    public static final int UPDATE_NONE = 4;
    public static final int UPDATE_ALL = 3;
    public static final int UPDATE_ALL_IMMEDIATE = 11;
    public static final float INDESTRUCTIBLE = -0x1.0p+0f;
    public static final float INSTANT = 0x0.0p+0f;
    public static final int UPDATE_LIMIT = 512;
    private static final int CACHE_SIZE = 2048;
    protected com.mojang.serialization.MapCodec<? extends net.minecraft.world.level.block.Block> codec() { throw new AssertionError(); }
    public Block(net.minecraft.world.level.block.state.BlockBehaviour.Properties arg0) { super((net.minecraft.world.level.block.state.BlockBehaviour.Properties) null); throw new AssertionError(); }
    public net.minecraft.world.item.Item asItem() { throw new AssertionError(); }
    protected net.minecraft.world.level.block.Block asBlock() { throw new AssertionError(); }
    public static boolean isShapeFullBlock(net.minecraft.world.phys.shapes.VoxelShape arg0) { throw new AssertionError(); }
    public boolean hasDynamicShape() { throw new AssertionError(); }
    public static final class BlockStatePairKey {
        public BlockStatePairKey(net.minecraft.world.level.block.state.BlockState arg0, net.minecraft.world.level.block.state.BlockState arg1, net.minecraft.core.Direction arg2) { throw new AssertionError(); }
    }
}
