package magicvrmemory.owo;

import org.objectweb.asm.Opcodes;
import org.objectweb.asm.tree.AbstractInsnNode;
import org.objectweb.asm.tree.ClassNode;
import org.objectweb.asm.tree.InsnList;
import org.objectweb.asm.tree.InsnNode;
import org.objectweb.asm.tree.JumpInsnNode;
import org.objectweb.asm.tree.LabelNode;
import org.objectweb.asm.tree.MethodInsnNode;
import org.objectweb.asm.tree.MethodNode;
import org.objectweb.asm.tree.TypeInsnNode;
import org.objectweb.asm.tree.VarInsnNode;

/** Makes owo-lib's item stack hook return before it creates a wrapper that would do nothing. */
public final class WrapperSkip {
    public static final String HOOK = "owo$injectDerivedComponentMap";
    private static final String WRAPPER = "io/wispforest/owo/ext/DerivedComponentMap";
    private static final String ITEM = "net/minecraft/world/level/ItemLike";

    private WrapperSkip() {
    }

    /** Returns false, with the class unchanged, when the hook is missing or has another shape. */
    public static boolean apply(ClassNode owner) {
        for (MethodNode method : owner.methods) {
            if (method.name.endsWith(HOOK)) {
                return method.desc.startsWith("(L" + ITEM + ";I") && apply(method);
            }
        }
        return false;
    }

    private static boolean apply(MethodNode method) {
        AbstractInsnNode wrap = null;
        for (AbstractInsnNode insn : method.instructions) {
            if (insn instanceof MethodInsnNode call && call.owner.equals("magicvrmemory/owo/OwoItems")) {
                return false;
            }
            if (insn.getOpcode() == Opcodes.NEW && ((TypeInsnNode) insn).desc.equals(WRAPPER)) {
                if (wrap != null) {
                    return false;
                }
                wrap = insn;
            }
        }
        if (wrap == null) {
            return false;
        }
        AbstractInsnNode start = wrap.getPrevious();
        while (start != null && start.getOpcode() < 0) {
            start = start.getPrevious();
        }
        // The stack must be empty at the insertion point, which holds only before "this.owo$derivedMap = new".
        if (!(start instanceof VarInsnNode self) || self.getOpcode() != Opcodes.ALOAD || self.var != 0) {
            return false;
        }
        LabelNode keep = new LabelNode();
        InsnList early = new InsnList();
        early.add(new VarInsnNode(Opcodes.ALOAD, 1));
        early.add(new MethodInsnNode(Opcodes.INVOKESTATIC, "magicvrmemory/owo/OwoItems", "plain",
                "(L" + ITEM + ";)Z", false));
        early.add(new JumpInsnNode(Opcodes.IFEQ, keep));
        early.add(new InsnNode(Opcodes.RETURN));
        early.add(keep);
        method.instructions.insertBefore(start, early);
        return true;
    }
}
