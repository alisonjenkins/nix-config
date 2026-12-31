package magicvrmemory.terrain;

import org.objectweb.asm.Handle;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.Type;
import org.objectweb.asm.tree.AbstractInsnNode;
import org.objectweb.asm.tree.ClassNode;
import org.objectweb.asm.tree.InsnList;
import org.objectweb.asm.tree.InsnNode;
import org.objectweb.asm.tree.InvokeDynamicInsnNode;
import org.objectweb.asm.tree.MethodInsnNode;
import org.objectweb.asm.tree.MethodNode;
import org.objectweb.asm.tree.TypeInsnNode;
import org.objectweb.asm.tree.VarInsnNode;

/**
 * Makes TerraBlender's namespace rule its own Predicate, so tryApply no longer creates a lambda for every block.
 * The lambda only reads the rule's final map, so the rule itself can answer the same question.
 */
public final class NamespaceRulePredicate {
    public static final String OWNER = "terrablender/worldgen/surface/NamespacedSurfaceRuleSource$NamespacedRule";
    private static final String METHOD = "tryApply";
    private static final String STATE = "net/minecraft/world/level/block/state/BlockState";
    private static final String KEY = "net/minecraft/resources/ResourceKey";
    private static final String PREDICATE = "java/util/function/Predicate";
    private static final String TRY_APPLY_DESC = "(III)L" + STATE + ";";
    private static final String LAMBDA = "lambda$tryApply$0";
    private static final String LAMBDA_DESC = "(L" + KEY + ";)Z";
    private static final String TEST = "test";
    private static final String TEST_DESC = "(Ljava/lang/Object;)Z";
    private static final String INDY_DESC = "(L" + OWNER + ";)L" + PREDICATE + ";";
    private static final String METAFACTORY = "java/lang/invoke/LambdaMetafactory";

    private NamespaceRulePredicate() {
    }

    /** Returns false, with the class unchanged, when the class is not the rule this edit knows. */
    public static boolean apply(ClassNode owner) {
        if (!owner.name.equals(OWNER) || owner.interfaces.contains(PREDICATE)) {
            return false;
        }
        MethodNode tryApply = null;
        MethodNode lambda = null;
        for (MethodNode method : owner.methods) {
            if (method.name.equals(TEST) && method.desc.equals(TEST_DESC)) {
                return false;
            }
            if (method.name.equals(METHOD) && method.desc.equals(TRY_APPLY_DESC)) {
                tryApply = method;
            }
            if (method.name.equals(LAMBDA) && method.desc.equals(LAMBDA_DESC)) {
                lambda = method;
            }
        }
        if (tryApply == null || lambda == null) {
            return false;
        }
        InvokeDynamicInsnNode indy = singleLambda(tryApply);
        if (indy == null) {
            return false;
        }
        tryApply.instructions.remove(indy);
        owner.interfaces.add(PREDICATE);
        owner.methods.add(bridge());
        return true;
    }

    /** The only invokedynamic in tryApply: the test lambda, created from the value of "this". */
    private static InvokeDynamicInsnNode singleLambda(MethodNode method) {
        InvokeDynamicInsnNode found = null;
        AbstractInsnNode previous = null;
        for (AbstractInsnNode insn : method.instructions) {
            if (insn.getOpcode() == Opcodes.INVOKEDYNAMIC) {
                if (found != null || !(insn instanceof InvokeDynamicInsnNode indy)) {
                    return null;
                }
                if (!isOwnLambda(indy) || previous == null || previous.getOpcode() != Opcodes.ALOAD
                        || ((VarInsnNode) previous).var != 0) {
                    return null;
                }
                found = indy;
            }
            if (insn.getOpcode() >= 0) {
                previous = insn;
            }
        }
        return found;
    }

    private static boolean isOwnLambda(InvokeDynamicInsnNode indy) {
        if (!indy.name.equals(TEST) || !indy.desc.equals(INDY_DESC) || indy.bsmArgs.length != 3) {
            return false;
        }
        if (!indy.bsm.getOwner().equals(METAFACTORY) || !indy.bsm.getName().equals("metafactory")) {
            return false;
        }
        return indy.bsmArgs[0].equals(Type.getMethodType(TEST_DESC))
                && indy.bsmArgs[1] instanceof Handle target
                && target.getOwner().equals(OWNER)
                && target.getName().equals(LAMBDA)
                && target.getDesc().equals(LAMBDA_DESC);
    }

    private static MethodNode bridge() {
        MethodNode test = new MethodNode(Opcodes.ACC_PUBLIC, TEST, TEST_DESC, null, null);
        InsnList body = test.instructions;
        body.add(new VarInsnNode(Opcodes.ALOAD, 0));
        body.add(new VarInsnNode(Opcodes.ALOAD, 1));
        body.add(new TypeInsnNode(Opcodes.CHECKCAST, KEY));
        body.add(new MethodInsnNode(Opcodes.INVOKESPECIAL, OWNER, LAMBDA, LAMBDA_DESC, false));
        body.add(new InsnNode(Opcodes.IRETURN));
        test.maxStack = 2;
        test.maxLocals = 2;
        return test;
    }
}
