package magicvrmemory.test;

import static magicvrmemory.test.Checks.check;

import java.io.InputStream;
import java.util.Arrays;
import java.util.Random;
import magicvrmemory.terrain.ScratchArraySwap;
import magicvrmemory.terrain.ScratchArrays;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassWriter;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.tree.AbstractInsnNode;
import org.objectweb.asm.tree.ClassNode;
import org.objectweb.asm.tree.MethodInsnNode;
import org.objectweb.asm.tree.MethodNode;

/** The lent arrays against new ones, and the edited sum against the original one. */
public final class DensitySumTest {
    public static void main(String[] args) throws Exception {
        arrays();
        sums();
        refusals();
        Checks.finish();
    }

    /** Has the loop and the nesting of vanilla's DensityFunctions.Ap2.fillArray. */
    public static class Sum {
        private final Sum left;
        private final Sum right;
        private final double value;

        public Sum(Sum left, Sum right, double value) {
            this.left = left;
            this.right = right;
            this.value = value;
        }

        public void fillArray(double[] out, int kind) {
            if (left == null) {
                for (int i = 0; i < out.length; i++) {
                    out[i] += value * i;
                }
                return;
            }
            left.fillArray(out, kind);
            switch (kind) {
                case 0:
                    double[] other = new double[out.length];
                    right.fillArray(other, kind);
                    for (int i = 0; i < out.length; i++) {
                        out[i] += other[i];
                    }
                    break;
                case 1:
                    Arrays.fill(out, value);
                    break;
                default:
                    break;
            }
        }
    }

    public static class TwoArrays {
        public void fillArray(double[] out) {
            double[] first = new double[out.length];
            double[] second = new double[out.length];
            for (int i = 0; i < out.length; i++) {
                out[i] = first[i] + second[i];
            }
        }
    }

    public static class NoLoop {
        public double[] kept;

        public void fillArray(double[] out) {
            kept = new double[out.length];
        }
    }

    private static void arrays() throws Exception {
        double[] first = ScratchArrays.take(8);
        double[] second = ScratchArrays.take(8);
        check("arrays: two in use are never the same", first != second);
        Arrays.fill(first, 5);
        ScratchArrays.giveBack(first);
        check("arrays: another length is new", ScratchArrays.take(9).length == 9);
        double[] again = ScratchArrays.take(8);
        check("arrays: reused", again == first);
        check("arrays: reused equals new", Arrays.equals(again, new double[8]));
        check("arrays: not lent twice", ScratchArrays.take(8) != again);
        ScratchArrays.giveBack(again);
        double[][] elsewhere = new double[1][];
        Thread thread = new Thread(() -> elsewhere[0] = ScratchArrays.take(8));
        thread.start();
        thread.join();
        check("arrays: threads never share", elsewhere[0] != again && ScratchArrays.take(8) == again);
        double[] huge = new double[4097];
        ScratchArrays.giveBack(huge);
        check("arrays: long ones are not kept", ScratchArrays.take(4097) != huge);
        double[][] many = new double[17][33];
        for (double[] array : many) {
            ScratchArrays.giveBack(array);
        }
        int kept = 0;
        for (int i = 0; i < many.length; i++) {
            double[] taken = ScratchArrays.take(33);
            kept += Arrays.stream(many).anyMatch(array -> array == taken) ? 1 : 0;
        }
        check("arrays: keeps at most 16", kept == 16);
    }

    private static void sums() throws Exception {
        ClassNode node = read(Sum.class);
        check("sum: applied", ScratchArraySwap.apply(node));
        check("sum: takes once and gives back once", calls(node, "take") == 1 && calls(node, "giveBack") == 1);
        check("sum: no array creation left", !creates(node));
        check("sum: second run changes nothing", !ScratchArraySwap.apply(node));
        ClassWriter writer = new ClassWriter(0);
        node.accept(writer);
        Class<?> edited = new ClassLoader(DensitySumTest.class.getClassLoader()) {
            Class<?> define(byte[] bytes) {
                return defineClass(Sum.class.getName(), bytes, 0, bytes.length);
            }
        }.define(writer.toByteArray());
        Random random = new Random(7);
        boolean same = true;
        for (int round = 0; round < 500; round++) {
            long seed = random.nextLong();
            int depth = 1 + random.nextInt(6);
            int length = 1 + random.nextInt(200);
            int kind = random.nextInt(10) == 0 ? 1 : 0;
            double[] expected = new double[length];
            double[] actual = new double[length];
            tree(new Random(seed), depth).fillArray(expected, kind);
            Object root = tree(edited, new Random(seed), depth);
            edited.getMethod("fillArray", double[].class, int.class).invoke(root, actual, kind);
            same &= Arrays.equals(expected, actual);
        }
        check("sum: 500 random nested sums equal the original", same);
    }

    private static void refusals() throws Exception {
        check("refuse: two arrays", !ScratchArraySwap.apply(read(TwoArrays.class)));
        ClassNode kept = read(NoLoop.class);
        check("refuse: array that is kept", !ScratchArraySwap.apply(kept));
        check("refuse: class unchanged", creates(kept) && calls(kept, "take") == 0);
    }

    private static Sum tree(Random random, int depth) {
        double value = random.nextDouble() - 0.5;
        return depth == 0 ? new Sum(null, null, value)
                : new Sum(tree(random, depth - 1), tree(random, depth - 1), value);
    }

    private static Object tree(Class<?> type, Random random, int depth) throws Exception {
        double value = random.nextDouble() - 0.5;
        Object left = depth == 0 ? null : tree(type, random, depth - 1);
        Object right = depth == 0 ? null : tree(type, random, depth - 1);
        return type.getConstructor(type, type, double.class).newInstance(left, right, value);
    }

    private static ClassNode read(Class<?> type) throws Exception {
        ClassNode node = new ClassNode();
        String path = type.getName().replace('.', '/') + ".class";
        try (InputStream in = type.getClassLoader().getResourceAsStream(path)) {
            new ClassReader(in).accept(node, 0);
        }
        return node;
    }

    private static int calls(ClassNode node, String name) {
        int found = 0;
        for (MethodNode method : node.methods) {
            for (AbstractInsnNode insn : method.instructions) {
                if (insn instanceof MethodInsnNode call && call.name.equals(name)
                        && call.owner.equals("magicvrmemory/terrain/ScratchArrays")) {
                    found++;
                }
            }
        }
        return found;
    }

    private static boolean creates(ClassNode node) {
        for (MethodNode method : node.methods) {
            for (AbstractInsnNode insn : method.instructions) {
                if (insn.getOpcode() == Opcodes.NEWARRAY) {
                    return true;
                }
            }
        }
        return false;
    }
}
