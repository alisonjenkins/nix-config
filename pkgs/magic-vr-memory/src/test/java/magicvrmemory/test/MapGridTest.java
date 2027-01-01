package magicvrmemory.test;

import static magicvrmemory.test.Checks.check;

import java.io.InputStream;
import java.util.Arrays;
import magicvrmemory.ftb.MapGridSwap;
import magicvrmemory.ftb.MapGrids;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassWriter;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.tree.AbstractInsnNode;
import org.objectweb.asm.tree.ClassNode;
import org.objectweb.asm.tree.MethodInsnNode;
import org.objectweb.asm.tree.MethodNode;

/** The reused grids against fresh ones, and the edit on the class in the FTB Chunks jar. */
public final class MapGridTest {
    private static final String TASK = "dev/ftb/mods/ftbchunks/client/map/RenderMapImageTask.class";

    public static void main(String[] args) throws Exception {
        grids();
        swap();
        Checks.finish();
    }

    private static void grids() throws Exception {
        Object[] kinds = {"foliage", "grass", "water"};
        int[][][] first = new int[kinds.length][][];
        for (int i = 0; i < kinds.length; i++) {
            first[i] = MapGrids.zeroed(20, 20, kinds[i]);
            for (int[] row : first[i]) {
                Arrays.fill(row, i + 1);
            }
        }
        check("grids: kinds never share", first[0][0][0] == 1 && first[1][0][0] == 2 && first[2][0][0] == 3);
        int[][] again = MapGrids.zeroed(20, 20, kinds[0]);
        check("grids: reused", again == first[0]);
        check("grids: reused grid equals a new one", Arrays.deepEquals(again, new int[20][20]));
        check("grids: other kinds keep their colours", first[1][19][19] == 2 && first[2][19][19] == 3);
        check("grids: new size", Arrays.deepEquals(MapGrids.zeroed(24, 24, kinds[0]), new int[24][24]));
        check("grids: not square", Arrays.deepEquals(MapGrids.zeroed(24, 5, kinds[0]), new int[24][5]));
        check("grids: empty", MapGrids.zeroed(0, 5, kinds[0]).length == 0);
        check("grids: unknown kind gets a new grid",
                MapGrids.zeroed(20, 20, "other") != MapGrids.zeroed(20, 20, "other"));
        int[][][] elsewhere = new int[1][][];
        Thread thread = new Thread(() -> elsewhere[0] = MapGrids.zeroed(20, 20, kinds[1]));
        thread.start();
        thread.join();
        check("grids: threads never share", elsewhere[0] != MapGrids.zeroed(20, 20, kinds[1]));
    }

    private static void swap() throws Exception {
        ClassNode node = new ClassNode();
        try (InputStream in = MapGridTest.class.getClassLoader().getResourceAsStream(TASK)) {
            new ClassReader(in).accept(node, 0);
        }
        int before = count(node, Opcodes.MULTIANEWARRAY);
        check("swap: applied to the real class", MapGridSwap.apply(node));
        check("swap: one array creation gone", count(node, Opcodes.MULTIANEWARRAY) == before - 1);
        int calls = 0;
        for (MethodNode method : node.methods) {
            for (AbstractInsnNode insn : method.instructions) {
                if (insn instanceof MethodInsnNode call && call.owner.equals("magicvrmemory/ftb/MapGrids")) {
                    calls++;
                    MapGrids.class.getMethod(call.name, int.class, int.class, Object.class);
                }
            }
        }
        check("swap: one call added", calls == 1);
        check("swap: second run changes nothing", !MapGridSwap.apply(node));
        ClassWriter writer = new ClassWriter(0);
        node.accept(writer);
        check("swap: class can be written", writer.toByteArray().length > 0);
    }

    private static int count(ClassNode node, int opcode) {
        int found = 0;
        for (MethodNode method : node.methods) {
            for (AbstractInsnNode insn : method.instructions) {
                if (insn.getOpcode() == opcode) {
                    found++;
                }
            }
        }
        return found;
    }
}
