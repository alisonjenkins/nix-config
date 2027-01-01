package magicvrmemory.test;

import static magicvrmemory.test.Checks.check;

import java.util.ArrayList;
import java.util.List;
import magicvrmemory.terrain.NamespaceRulePredicate;
import org.objectweb.asm.Handle;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.Type;
import org.objectweb.asm.tree.AbstractInsnNode;
import org.objectweb.asm.tree.ClassNode;
import org.objectweb.asm.tree.InsnNode;
import org.objectweb.asm.tree.InvokeDynamicInsnNode;
import org.objectweb.asm.tree.MethodInsnNode;
import org.objectweb.asm.tree.MethodNode;
import org.objectweb.asm.tree.TypeInsnNode;
import org.objectweb.asm.tree.VarInsnNode;

/** The namespace rule answers the lambda's question itself, and the edit refuses any other shape. */
public final class NamespaceRulePredicateTest {
    private static final String OWNER = NamespaceRulePredicate.OWNER;
    private static final String KEY = "net/minecraft/resources/ResourceKey";
    private static final String PREDICATE = "java/util/function/Predicate";
    private static final String TRY_APPLY = "tryApply";
    private static final String TRY_APPLY_DESC = "(III)Lnet/minecraft/world/level/block/state/BlockState;";
    private static final String LAMBDA = "lambda$tryApply$0";
    private static final String LAMBDA_DESC = "(L" + KEY + ";)Z";
    private static final String TEST_DESC = "(Ljava/lang/Object;)Z";
    private static final Handle METAFACTORY = new Handle(Opcodes.H_INVOKESTATIC,
            "java/lang/invoke/LambdaMetafactory", "metafactory",
            "(Ljava/lang/invoke/MethodHandles$Lookup;Ljava/lang/String;Ljava/lang/invoke/MethodType;"
                    + "Ljava/lang/invoke/MethodType;Ljava/lang/invoke/MethodHandle;"
                    + "Ljava/lang/invoke/MethodType;)Ljava/lang/invoke/CallSite;", false);

    public static void main(String[] args) {
        ClassNode rule = rule(OWNER, true, true, indy(LAMBDA));
        List<String> interfacesBefore = new ArrayList<>(rule.interfaces);
        check("predicate: applied", NamespaceRulePredicate.apply(rule));
        check("predicate: implements Predicate", rule.interfaces.equals(List.of(PREDICATE)));
        check("predicate: interfaces before were empty", interfacesBefore.isEmpty());
        check("predicate: no invokedynamic left in tryApply", indyCount(method(rule, TRY_APPLY)) == 0);
        check("predicate: this is still the first argument",
                method(rule, TRY_APPLY).instructions.getFirst() instanceof VarInsnNode load
                        && load.getOpcode() == Opcodes.ALOAD && load.var == 0);
        check("predicate: bridge casts to the key and calls the lambda",
                calls(method(rule, "test")).equals(List.of("CHECKCAST " + KEY, LAMBDA)));
        check("predicate: bridge is public", (method(rule, "test").access & Opcodes.ACC_PUBLIC) != 0);
        List<String> afterFirst = describe(rule);
        check("predicate: second run changes nothing", !NamespaceRulePredicate.apply(rule)
                && describe(rule).equals(afterFirst));

        refused("other owner", rule("terrablender/Other", true, true, indy(LAMBDA)));
        refused("no tryApply", rule(OWNER, false, true, indy(LAMBDA)));
        refused("no lambda method", rule(OWNER, true, false, indy(LAMBDA)));
        refused("two lambdas", rule(OWNER, true, true, indy(LAMBDA), indy(LAMBDA)));
        refused("other lambda name", rule(OWNER, true, true, indy("lambda$other$1")));
        refused("lambda not fed by this", rule(OWNER, true, true, false, indy(LAMBDA)));
        refused("test method already there", withTest(rule(OWNER, true, true, indy(LAMBDA))));
        Checks.finish();
    }

    private static void refused(String label, ClassNode rule) {
        List<String> before = describe(rule);
        check("refuse: " + label, !NamespaceRulePredicate.apply(rule) && describe(rule).equals(before));
    }

    /** A tryApply with the given lambdas, each fed by "this" unless thisFed is false. */
    private static ClassNode rule(String name, boolean withTryApply, boolean withLambda,
            InvokeDynamicInsnNode... indys) {
        return rule(name, withTryApply, withLambda, true, indys);
    }

    private static ClassNode rule(String name, boolean withTryApply, boolean withLambda, boolean thisFed,
            InvokeDynamicInsnNode... indys) {
        ClassNode node = new ClassNode();
        node.name = name;
        node.superName = "java/lang/Object";
        if (withTryApply) {
            MethodNode method = new MethodNode(Opcodes.ACC_PUBLIC, TRY_APPLY, TRY_APPLY_DESC, null, null);
            for (InvokeDynamicInsnNode indy : indys) {
                method.instructions.add(new VarInsnNode(Opcodes.ALOAD, 0));
                if (!thisFed) {
                    method.instructions.add(new InsnNode(Opcodes.POP));
                    method.instructions.add(new InsnNode(Opcodes.ACONST_NULL));
                }
                method.instructions.add(indy);
                method.instructions.add(new InsnNode(Opcodes.POP));
            }
            method.instructions.add(new InsnNode(Opcodes.ACONST_NULL));
            method.instructions.add(new InsnNode(Opcodes.ARETURN));
            node.methods.add(method);
        }
        if (withLambda) {
            node.methods.add(new MethodNode(Opcodes.ACC_PRIVATE, LAMBDA, LAMBDA_DESC, null, null));
        }
        return node;
    }

    private static ClassNode withTest(ClassNode node) {
        node.methods.add(new MethodNode(Opcodes.ACC_PUBLIC, "test", TEST_DESC, null, null));
        return node;
    }

    private static InvokeDynamicInsnNode indy(String lambda) {
        return new InvokeDynamicInsnNode("test", "(L" + OWNER + ";)L" + PREDICATE + ";", METAFACTORY,
                Type.getMethodType(TEST_DESC),
                new Handle(Opcodes.H_INVOKESPECIAL, OWNER, lambda, LAMBDA_DESC, false),
                Type.getMethodType(LAMBDA_DESC));
    }

    private static MethodNode method(ClassNode node, String name) {
        for (MethodNode method : node.methods) {
            if (method.name.equals(name)) {
                return method;
            }
        }
        return null;
    }

    private static int indyCount(MethodNode method) {
        int count = 0;
        for (AbstractInsnNode insn : method.instructions) {
            if (insn.getOpcode() == Opcodes.INVOKEDYNAMIC) {
                count++;
            }
        }
        return count;
    }

    private static List<String> calls(MethodNode method) {
        List<String> out = new ArrayList<>();
        for (AbstractInsnNode insn : method.instructions) {
            if (insn instanceof MethodInsnNode call) {
                out.add(call.name);
            } else if (insn instanceof TypeInsnNode cast) {
                out.add("CHECKCAST " + cast.desc);
            }
        }
        return out;
    }

    private static List<String> describe(ClassNode node) {
        List<String> out = new ArrayList<>(node.interfaces);
        for (MethodNode method : node.methods) {
            out.add(method.name + method.desc + " " + method.instructions.size());
        }
        return out;
    }
}
