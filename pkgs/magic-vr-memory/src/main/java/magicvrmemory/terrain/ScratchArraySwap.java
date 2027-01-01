package magicvrmemory.terrain;

import org.objectweb.asm.Opcodes;
import org.objectweb.asm.tree.AbstractInsnNode;
import org.objectweb.asm.tree.ClassNode;
import org.objectweb.asm.tree.IntInsnNode;
import org.objectweb.asm.tree.JumpInsnNode;
import org.objectweb.asm.tree.MethodInsnNode;
import org.objectweb.asm.tree.MethodNode;
import org.objectweb.asm.tree.VarInsnNode;

/** Makes the sum of two density functions borrow its array from ScratchArrays. No Mixin injector can. */
public final class ScratchArraySwap {
    public static final String METHOD = "fillArray";
    private static final String HELPER = "magicvrmemory/terrain/ScratchArrays";

    private ScratchArraySwap() {
    }

    /** Returns false, with the class unchanged, unless the method looks exactly like vanilla's. */
    public static boolean apply(ClassNode owner) {
        for (MethodNode method : owner.methods) {
            if (method.name.equals(METHOD) && method.desc.startsWith("([D")) {
                return apply(method);
            }
        }
        return false;
    }

    private static boolean apply(MethodNode method) {
        IntInsnNode creation = null;
        for (AbstractInsnNode insn : method.instructions) {
            if (insn.getOpcode() == Opcodes.NEWARRAY) {
                if (creation != null) {
                    return false;
                }
                creation = (IntInsnNode) insn;
            }
        }
        if (creation == null || creation.operand != Opcodes.T_DOUBLE
                || !(next(creation) instanceof VarInsnNode store) || store.getOpcode() != Opcodes.ASTORE) {
            return false;
        }
        AbstractInsnNode exit = store;
        while (exit != null && exit.getOpcode() != Opcodes.IF_ICMPGE) {
            exit = next(exit);
        }
        if (exit == null) {
            return false;
        }
        AbstractInsnNode afterLoop = next(((JumpInsnNode) exit).label);
        if (afterLoop == null
                || (afterLoop.getOpcode() != Opcodes.GOTO && afterLoop.getOpcode() != Opcodes.RETURN)) {
            return false;
        }
        method.instructions.insertBefore(afterLoop, new VarInsnNode(Opcodes.ALOAD, store.var));
        method.instructions.insertBefore(afterLoop,
                new MethodInsnNode(Opcodes.INVOKESTATIC, HELPER, "giveBack", "([D)V", false));
        method.instructions.set(creation,
                new MethodInsnNode(Opcodes.INVOKESTATIC, HELPER, "take", "(I)[D", false));
        return true;
    }

    private static AbstractInsnNode next(AbstractInsnNode insn) {
        AbstractInsnNode next = insn.getNext();
        while (next != null && next.getOpcode() < 0) {
            next = next.getNext();
        }
        return next;
    }
}
