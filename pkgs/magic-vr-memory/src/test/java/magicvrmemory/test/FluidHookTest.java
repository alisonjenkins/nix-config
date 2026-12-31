package magicvrmemory.test;

import static magicvrmemory.test.Checks.check;

import java.util.ArrayList;
import java.util.List;
import magicvrmemory.terrain.FluidHookSkip;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.tree.AbstractInsnNode;
import org.objectweb.asm.tree.ClassNode;
import org.objectweb.asm.tree.InsnNode;
import org.objectweb.asm.tree.MethodInsnNode;
import org.objectweb.asm.tree.MethodNode;
import org.objectweb.asm.tree.VarInsnNode;

/** Where the water and lava question goes, and which hooks make the edit refuse. */
public final class FluidHookTest {
    private static final String STATE = "net/minecraft/world/level/block/state/BlockState";
    private static final String CHUNK = "net/minecraft/world/level/levelgen/NoiseChunk";
    private static final String CALLBACK =
            "org/spongepowered/asm/mixin/injection/callback/CallbackInfoReturnable";
    private static final String YUNG = "handler$zef000$yungsapi$dontFillMarkedPositions";
    private static final String IRON = "handler$dnj000$irons_spellbooks$cancelAquifierGeneration";

    public static void main(String[] args) {
        ClassNode both = chunk(YUNG, IRON);
        check("hooks: applied to both", FluidHookSkip.apply(both));
        check("hooks: asks once, before the first hook",
                calls(both).equals(List.of("calculate", "matter", "<init>", YUNG, "<init>", IRON)));
        check("hooks: a block that does not matter returns at once", returnsRightAfterQuestion(both));
        check("hooks: second run changes nothing", !FluidHookSkip.apply(both));
        check("hooks: applied to one", FluidHookSkip.apply(chunk(IRON)));

        refused("unknown hook after", YUNG, IRON, "handler$abc000$othermod$changeStone");
        refused("unknown hook before", "handler$abc000$othermod$changeStone", YUNG);
        refused("no hooks");
        ClassNode noMethod = new ClassNode();
        check("refuse: method missing", !FluidHookSkip.apply(noMethod));
        Checks.finish();
    }

    private static void refused(String label, String... hooks) {
        ClassNode node = chunk(hooks);
        List<String> before = calls(node);
        check("refuse: " + label, !FluidHookSkip.apply(node) && calls(node).equals(before));
    }

    /** The method as Mixin leaves it: calculate, then per hook a callback object and the call. */
    private static ClassNode chunk(String... hooks) {
        ClassNode node = new ClassNode();
        node.name = CHUNK;
        MethodNode method = new MethodNode(Opcodes.ACC_PROTECTED, "getInterpolatedState", "()L" + STATE + ";",
                null, null);
        method.instructions.add(new VarInsnNode(Opcodes.ALOAD, 0));
        method.instructions.add(new MethodInsnNode(Opcodes.INVOKEINTERFACE, CHUNK + "$BlockStateFiller",
                "calculate", "()L" + STATE + ";", true));
        for (String hook : hooks) {
            method.instructions.add(new MethodInsnNode(Opcodes.INVOKESPECIAL, CALLBACK, "<init>", "()V", false));
            method.instructions.add(new MethodInsnNode(Opcodes.INVOKEVIRTUAL, CHUNK, hook, "()V", false));
        }
        method.instructions.add(new InsnNode(Opcodes.ARETURN));
        node.methods.add(method);
        return node;
    }

    private static List<String> calls(ClassNode node) {
        List<String> names = new ArrayList<>();
        for (AbstractInsnNode insn : node.methods.get(0).instructions) {
            if (insn instanceof MethodInsnNode call) {
                names.add(call.name);
            }
        }
        return names;
    }

    private static boolean returnsRightAfterQuestion(ClassNode node) {
        for (AbstractInsnNode insn : node.methods.get(0).instructions) {
            if (insn instanceof MethodInsnNode call && call.name.equals("matter")) {
                return call.getPrevious().getOpcode() == Opcodes.DUP
                        && call.getNext().getOpcode() == Opcodes.IFNE
                        && call.getNext().getNext().getOpcode() == Opcodes.ARETURN;
            }
        }
        return false;
    }
}
