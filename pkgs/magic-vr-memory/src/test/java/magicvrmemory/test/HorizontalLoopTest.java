package magicvrmemory.test;

import static magicvrmemory.test.Checks.check;

import java.io.InputStream;
import java.lang.reflect.Method;
import magicvrmemory.terrain.HorizontalLoopSwap;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassWriter;
import org.objectweb.asm.tree.AbstractInsnNode;
import org.objectweb.asm.tree.ClassNode;
import org.objectweb.asm.tree.MethodInsnNode;
import org.objectweb.asm.tree.MethodNode;

/** The swapped walks give the same answers as the iterator walks, over many seeds, and refuse other shapes. */
public final class HorizontalLoopTest {
    private static final String PLANE = "magicvrmemory/test/FakePlane";
    private static final String FACES = "magicvrmemory/test/FakeFaces";

    public static void main(String[] args) throws Exception {
        ClassNode sample = read("WalkSample");
        int instructions = count(sample);
        check("walk: refused when two walks are expected to be three",
                !HorizontalLoopSwap.apply(sample, PLANE, FACES, 3) && count(sample) == instructions);
        check("walk: refused when the plane is not there",
                !HorizontalLoopSwap.apply(sample, "magicvrmemory/test/NoPlane", FACES, 2)
                        && count(sample) == instructions);
        check("walk: refused when next() is discarded", !HorizontalLoopSwap.apply(read("WalkOdd"), PLANE, FACES, 1));

        check("walk: applied to two walks", HorizontalLoopSwap.apply(sample, PLANE, FACES, 2));
        check("walk: no iterator left on the plane", iteratorCalls(sample) == 0);
        check("walk: second run changes nothing", !HorizontalLoopSwap.apply(sample, PLANE, FACES, 2));

        sample.name = "magicvrmemory/test/WalkSampleSwapped";
        ClassWriter writer = new ClassWriter(ClassWriter.COMPUTE_FRAMES) {
            @Override
            protected String getCommonSuperClass(String first, String second) {
                return "java/lang/Object";
            }
        };
        sample.accept(writer);
        Class<?> swapped = new Loader(HorizontalLoopTest.class.getClassLoader())
                .define("magicvrmemory.test.WalkSampleSwapped", writer.toByteArray());
        Method swappedWalk = swapped.getMethod("walk", int.class);

        int differences = 0;
        for (int seed = -2000; seed <= 2000; seed++) {
            long before = WalkSample.walk(seed);
            long after = (long) swappedWalk.invoke(null, seed);
            if (before != after) {
                differences++;
            }
        }
        check("walk: same result for 4001 seeds", differences == 0);
        Checks.finish();
    }

    private static ClassNode read(String name) throws Exception {
        try (InputStream in = HorizontalLoopTest.class.getClassLoader()
                .getResourceAsStream("magicvrmemory/test/" + name + ".class")) {
            ClassNode node = new ClassNode();
            new ClassReader(in.readAllBytes()).accept(node, 0);
            return node;
        }
    }

    private static int count(ClassNode node) {
        int total = 0;
        for (MethodNode method : node.methods) {
            total += method.instructions.size();
        }
        return total;
    }

    private static int iteratorCalls(ClassNode node) {
        int calls = 0;
        for (MethodNode method : node.methods) {
            for (AbstractInsnNode insn : method.instructions) {
                if (insn instanceof MethodInsnNode call && call.owner.equals(PLANE)) {
                    calls++;
                }
            }
        }
        return calls;
    }

    private static final class Loader extends ClassLoader {
        Loader(ClassLoader parent) {
            super(parent);
        }

        Class<?> define(String binaryName, byte[] bytes) {
            return defineClass(binaryName, bytes, 0, bytes.length);
        }
    }
}
