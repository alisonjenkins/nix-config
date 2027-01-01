package magicvrmemory.terrain;

import java.util.ArrayList;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Map;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.tree.AbstractInsnNode;
import org.objectweb.asm.tree.ClassNode;
import org.objectweb.asm.tree.FieldInsnNode;
import org.objectweb.asm.tree.IincInsnNode;
import org.objectweb.asm.tree.InsnList;
import org.objectweb.asm.tree.InsnNode;
import org.objectweb.asm.tree.JumpInsnNode;
import org.objectweb.asm.tree.MethodInsnNode;
import org.objectweb.asm.tree.MethodNode;
import org.objectweb.asm.tree.TypeInsnNode;
import org.objectweb.asm.tree.VarInsnNode;

/**
 * Turns each walk over Direction.Plane.HORIZONTAL into an index loop over the same faces, in the same order,
 * so the walk makes no iterator. Every walk of the class changes, or none does.
 */
public final class HorizontalLoopSwap {
    public static final String PLANE = "net/minecraft/core/Direction$Plane";
    public static final String FACES = "magicvrmemory/terrain/HorizontalFaces";
    /** getFlow (2), getNewLiquid, getSlopeDistance, sourceNeighborCount and getSpread in FlowingFluid. */
    public static final int EXPECTED_WALKS = 6;
    private static final String DIRECTION = "net/minecraft/core/Direction";
    private static final String ITERATOR = "java/util/Iterator";
    private static final String WALK_DESC = "()Ljava/util/Iterator;";

    private HorizontalLoopSwap() {
    }

    public static boolean apply(ClassNode owner) {
        return apply(owner, PLANE, FACES, EXPECTED_WALKS);
    }

    /** Returns false, with the class unchanged, unless every walk over the plane has the expected shape. */
    public static boolean apply(ClassNode owner, String plane, String faces, int expectedWalks) {
        List<Walk> walks = new ArrayList<>();
        for (MethodNode method : owner.methods) {
            for (AbstractInsnNode insn : method.instructions) {
                if (isWalk(insn, plane)) {
                    Walk walk = Walk.read(method, (MethodInsnNode) insn, plane);
                    if (walk == null) {
                        return false;
                    }
                    walks.add(walk);
                }
            }
        }
        if (walks.size() != expectedWalks) {
            return false;
        }
        Map<MethodNode, Integer> nextFree = new IdentityHashMap<>();
        for (Walk walk : walks) {
            nextFree.merge(walk.method, walk.method.maxLocals, Math::max);
        }
        for (Walk walk : walks) {
            int array = nextFree.get(walk.method);
            int index = array + 1;
            nextFree.put(walk.method, array + 2);
            walk.rewrite(array, index, faces);
        }
        for (Map.Entry<MethodNode, Integer> entry : nextFree.entrySet()) {
            entry.getKey().maxLocals = entry.getValue();
        }
        return true;
    }

    private static boolean isWalk(AbstractInsnNode insn, String plane) {
        return insn instanceof MethodInsnNode call && call.getOpcode() == Opcodes.INVOKEVIRTUAL
                && call.owner.equals(plane) && call.name.equals("iterator") && call.desc.equals(WALK_DESC);
    }

    private static AbstractInsnNode previous(AbstractInsnNode insn) {
        AbstractInsnNode previous = insn.getPrevious();
        while (previous != null && previous.getOpcode() < 0) {
            previous = previous.getPrevious();
        }
        return previous;
    }

    private static AbstractInsnNode next(AbstractInsnNode insn) {
        AbstractInsnNode next = insn.getNext();
        while (next != null && next.getOpcode() < 0) {
            next = next.getNext();
        }
        return next;
    }

    private static boolean isIteratorCall(AbstractInsnNode insn, String name, String desc) {
        return insn instanceof MethodInsnNode call && call.owner.equals(ITERATOR) && call.name.equals(name)
                && call.desc.equals(desc);
    }

    /** One `for (x : PLANE.HORIZONTAL)` as javac writes it: the iterator sits in one local. */
    private static final class Walk {
        final MethodNode method;
        final FieldInsnNode source;
        final MethodInsnNode walk;
        final VarInsnNode store;
        final VarInsnNode hasNextLoad;
        final MethodInsnNode hasNext;
        final JumpInsnNode exit;
        final VarInsnNode nextLoad;
        final MethodInsnNode next;
        final TypeInsnNode cast;

        private Walk(MethodNode method, FieldInsnNode source, MethodInsnNode walk, VarInsnNode store,
                VarInsnNode hasNextLoad, MethodInsnNode hasNext, JumpInsnNode exit, VarInsnNode nextLoad,
                MethodInsnNode next, TypeInsnNode cast) {
            this.method = method;
            this.source = source;
            this.walk = walk;
            this.store = store;
            this.hasNextLoad = hasNextLoad;
            this.hasNext = hasNext;
            this.exit = exit;
            this.nextLoad = nextLoad;
            this.next = next;
            this.cast = cast;
        }

        /** Returns null unless the walk has exactly the shape the rewrite expects. */
        static Walk read(MethodNode method, MethodInsnNode walk, String plane) {
            if (!(previous(walk) instanceof FieldInsnNode source) || source.getOpcode() != Opcodes.GETSTATIC
                    || !source.owner.equals(plane) || !source.name.equals("HORIZONTAL")) {
                return null;
            }
            if (!(next(walk) instanceof VarInsnNode store) || store.getOpcode() != Opcodes.ASTORE) {
                return null;
            }
            VarInsnNode hasNextLoad = null;
            VarInsnNode nextLoad = null;
            for (AbstractInsnNode insn = store.getNext(); insn != null; insn = insn.getNext()) {
                if (!(insn instanceof VarInsnNode use) || use.var != store.var) {
                    continue;
                }
                if (use.getOpcode() == Opcodes.ASTORE) {
                    break;
                }
                if (use.getOpcode() != Opcodes.ALOAD) {
                    return null;
                }
                AbstractInsnNode after = next(use);
                if (isIteratorCall(after, "hasNext", "()Z") && hasNextLoad == null) {
                    hasNextLoad = use;
                } else if (isIteratorCall(after, "next", "()Ljava/lang/Object;") && nextLoad == null) {
                    nextLoad = use;
                } else {
                    return null;
                }
            }
            if (hasNextLoad == null || nextLoad == null) {
                return null;
            }
            if (!(next(hasNextLoad) instanceof MethodInsnNode hasNext)
                    || !(next(hasNext) instanceof JumpInsnNode exit) || exit.getOpcode() != Opcodes.IFEQ
                    || next(exit) != nextLoad) {
                return null;
            }
            if (!(next(nextLoad) instanceof MethodInsnNode next)
                    || !(next(next) instanceof TypeInsnNode cast) || cast.getOpcode() != Opcodes.CHECKCAST
                    || !cast.desc.equals(DIRECTION)
                    || !(next(cast) instanceof VarInsnNode element) || element.getOpcode() != Opcodes.ASTORE) {
                return null;
            }
            return new Walk(method, source, walk, store, hasNextLoad, hasNext, exit, nextLoad, next, cast);
        }

        void rewrite(int array, int index, String faces) {
            InsnList list = method.instructions;
            InsnList head = new InsnList();
            head.add(new MethodInsnNode(Opcodes.INVOKESTATIC, faces, "get", "()[L" + DIRECTION + ";", false));
            head.add(new VarInsnNode(Opcodes.ASTORE, array));
            head.add(new InsnNode(Opcodes.ICONST_0));
            head.add(new VarInsnNode(Opcodes.ISTORE, index));
            list.insertBefore(source, head);
            list.remove(source);
            list.remove(walk);
            list.remove(store);

            list.set(hasNextLoad, new VarInsnNode(Opcodes.ILOAD, index));
            InsnList length = new InsnList();
            length.add(new VarInsnNode(Opcodes.ALOAD, array));
            length.add(new InsnNode(Opcodes.ARRAYLENGTH));
            list.insertBefore(hasNext, length);
            list.remove(hasNext);
            list.insertBefore(exit, new JumpInsnNode(Opcodes.IF_ICMPGE, exit.label));
            list.remove(exit);

            list.set(nextLoad, new VarInsnNode(Opcodes.ALOAD, array));
            list.set(next, new VarInsnNode(Opcodes.ILOAD, index));
            InsnList take = new InsnList();
            take.add(new InsnNode(Opcodes.AALOAD));
            take.add(new IincInsnNode(index, 1));
            list.insertBefore(cast, take);
            list.remove(cast);
        }
    }
}
