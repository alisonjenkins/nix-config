// Compile-only stub: signatures only, never packaged.
package com.mojang.blaze3d.vertex;

public record VertexFormatElement(int id, int index, com.mojang.blaze3d.vertex.VertexFormatElement.Type type, com.mojang.blaze3d.vertex.VertexFormatElement.Usage usage, int count) {
    public static final int MAX_COUNT = 32;
    public java.lang.String toString() { throw new AssertionError(); }
    public final int hashCode() { throw new AssertionError(); }
    public final boolean equals(java.lang.Object arg0) { throw new AssertionError(); }
    public static enum Type {
        FLOAT, UBYTE, BYTE, USHORT, SHORT, UINT, INT;
    }
    public static enum Usage implements net.neoforged.fml.common.asm.enumextension.IExtensibleEnum {
        POSITION, NORMAL, COLOR, UV, GENERIC;
    }
}
