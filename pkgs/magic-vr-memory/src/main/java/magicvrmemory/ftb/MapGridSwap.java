package magicvrmemory.ftb;

import org.objectweb.asm.Opcodes;
import org.objectweb.asm.tree.AbstractInsnNode;
import org.objectweb.asm.tree.ClassNode;
import org.objectweb.asm.tree.MethodInsnNode;
import org.objectweb.asm.tree.MethodNode;
import org.objectweb.asm.tree.MultiANewArrayInsnNode;
import org.objectweb.asm.tree.VarInsnNode;

/** Makes initColors take its grid from MapGrids. No Mixin injector can replace a multi-dimensional array. */
public final class MapGridSwap {
    public static final String METHOD = "initColors";
    public static final String METHOD_DESC = "(Ldev/ftb/mods/ftbchunks/client/map/BiomeBlendMode;"
            + "Ldev/ftb/mods/ftbchunks/client/map/MapRegionData;"
            + "Ldev/ftb/mods/ftbchunks/client/map/ColorsFromRegion;)[[I";
    private static final int KIND_PARAMETER = 3;

    private MapGridSwap() {
    }

    /** Returns false, with the class unchanged, unless the method creates exactly one grid. */
    public static boolean apply(ClassNode owner) {
        for (MethodNode method : owner.methods) {
            if (method.name.equals(METHOD) && method.desc.equals(METHOD_DESC)) {
                return apply(method);
            }
        }
        return false;
    }

    private static boolean apply(MethodNode method) {
        MultiANewArrayInsnNode creation = null;
        for (AbstractInsnNode insn : method.instructions) {
            if (insn instanceof MultiANewArrayInsnNode array) {
                if (creation != null) {
                    return false;
                }
                creation = array;
            } else if (insn.getOpcode() == Opcodes.ASTORE && ((VarInsnNode) insn).var == KIND_PARAMETER) {
                return false;
            }
        }
        if (creation == null || creation.dims != 2 || !creation.desc.equals("[[I")) {
            return false;
        }
        method.instructions.insertBefore(creation, new VarInsnNode(Opcodes.ALOAD, KIND_PARAMETER));
        method.instructions.set(creation, new MethodInsnNode(Opcodes.INVOKESTATIC, "magicvrmemory/ftb/MapGrids",
                "zeroed", "(IILjava/lang/Object;)[[I", false));
        method.maxStack++;
        return true;
    }
}
