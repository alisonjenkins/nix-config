package magicvrmemory.terrain;

import java.util.List;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.tree.AbstractInsnNode;
import org.objectweb.asm.tree.ClassNode;
import org.objectweb.asm.tree.InsnList;
import org.objectweb.asm.tree.InsnNode;
import org.objectweb.asm.tree.JumpInsnNode;
import org.objectweb.asm.tree.LabelNode;
import org.objectweb.asm.tree.MethodInsnNode;
import org.objectweb.asm.tree.MethodNode;

/** Returns a block that is not water or lava before two mods' hooks, which create an object each to ignore it. */
public final class FluidHookSkip {
    public static final String METHOD = "getInterpolatedState";
    private static final String STATE = "net/minecraft/world/level/block/state/BlockState";
    private static final String CALLBACK =
            "org/spongepowered/asm/mixin/injection/callback/CallbackInfoReturnable";
    private static final List<String> KNOWN =
            List.of("yungsapi$dontFillMarkedPositions", "irons_spellbooks$cancelAquifierGeneration");

    private FluidHookSkip() {
    }

    /** Returns false, with the class unchanged, when a hook it does not know could want every block. */
    public static boolean apply(ClassNode owner) {
        for (MethodNode method : owner.methods) {
            if (method.name.equals(METHOD) && method.desc.equals("()L" + STATE + ";")) {
                return apply(method);
            }
        }
        return false;
    }

    private static boolean apply(MethodNode method) {
        MethodInsnNode calculate = null;
        int hooks = 0;
        for (AbstractInsnNode insn : method.instructions) {
            if (insn.getOpcode() == Opcodes.INVOKEDYNAMIC) {
                return false;
            }
            if (!(insn instanceof MethodInsnNode call)) {
                continue;
            }
            if (calculate == null) {
                if (!call.name.equals("calculate")) {
                    return false;
                }
                calculate = call;
            } else if (KNOWN.stream().anyMatch(call.name::endsWith)) {
                hooks++;
            } else if (!call.owner.equals(CALLBACK)) {
                return false;
            }
        }
        if (hooks == 0) {
            return false;
        }
        LabelNode ask = new LabelNode();
        InsnList early = new InsnList();
        early.add(new InsnNode(Opcodes.DUP));
        early.add(new MethodInsnNode(Opcodes.INVOKESTATIC, "magicvrmemory/terrain/FluidHooks", "matter",
                "(L" + STATE + ";)Z", false));
        early.add(new JumpInsnNode(Opcodes.IFNE, ask));
        early.add(new InsnNode(Opcodes.ARETURN));
        early.add(ask);
        method.instructions.insert(calculate, early);
        method.maxStack = Math.max(method.maxStack, 2);
        return true;
    }
}
