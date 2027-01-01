// Compile-only stub: signatures only, never packaged.
package net.minecraft.world.level.block.state;

public abstract class BlockBehaviour implements net.minecraft.world.flag.FeatureElement {
    public BlockBehaviour(net.minecraft.world.level.block.state.BlockBehaviour.Properties arg0) { throw new AssertionError(); }
    public net.minecraft.world.flag.FeatureFlagSet requiredFeatures() { throw new AssertionError(); }
    public static abstract class BlockStateBase extends net.minecraft.world.level.block.state.StateHolder<net.minecraft.world.level.block.Block, net.minecraft.world.level.block.state.BlockState> {
        protected BlockStateBase(net.minecraft.world.level.block.Block arg0, it.unimi.dsi.fastutil.objects.Reference2ObjectArrayMap<net.minecraft.world.level.block.state.properties.Property<?>, java.lang.Comparable<?>> arg1, com.mojang.serialization.MapCodec<net.minecraft.world.level.block.state.BlockState> arg2) { super((net.minecraft.world.level.block.Block) null, (it.unimi.dsi.fastutil.objects.Reference2ObjectArrayMap) null, (com.mojang.serialization.MapCodec) null); throw new AssertionError(); }
        public net.minecraft.world.level.block.Block getBlock() { throw new AssertionError(); }
        public boolean is(net.minecraft.world.level.block.Block arg0) { throw new AssertionError(); }
        public net.minecraft.world.phys.shapes.VoxelShape getCollisionShape(net.minecraft.world.level.BlockGetter arg0, net.minecraft.core.BlockPos arg1) { throw new AssertionError(); }
        public boolean canOcclude() { throw new AssertionError(); }
        public net.minecraft.world.phys.shapes.VoxelShape getOcclusionShape(net.minecraft.world.level.BlockGetter arg0, net.minecraft.core.BlockPos arg1) { throw new AssertionError(); }
        public net.minecraft.world.phys.shapes.VoxelShape getShape(net.minecraft.world.level.BlockGetter arg0, net.minecraft.core.BlockPos arg1) { throw new AssertionError(); }
        public net.minecraft.world.phys.shapes.VoxelShape getFaceOcclusionShape(net.minecraft.world.level.BlockGetter arg0, net.minecraft.core.BlockPos arg1, net.minecraft.core.Direction arg2) { throw new AssertionError(); }
    }
    public static class Properties {
        private Properties() { throw new AssertionError(); }
    }
}
