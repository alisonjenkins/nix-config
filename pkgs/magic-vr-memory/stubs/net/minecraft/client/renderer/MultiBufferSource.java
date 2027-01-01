// Compile-only stub: signatures only, never packaged.
package net.minecraft.client.renderer;

public interface MultiBufferSource {
    public static class BufferSource implements net.minecraft.client.renderer.MultiBufferSource {
        protected BufferSource(com.mojang.blaze3d.vertex.ByteBufferBuilder arg0, java.util.SequencedMap<net.minecraft.client.renderer.RenderType, com.mojang.blaze3d.vertex.ByteBufferBuilder> arg1) { throw new AssertionError(); }
        public com.mojang.blaze3d.vertex.VertexConsumer getBuffer(net.minecraft.client.renderer.RenderType arg0) { throw new AssertionError(); }
    }
}
