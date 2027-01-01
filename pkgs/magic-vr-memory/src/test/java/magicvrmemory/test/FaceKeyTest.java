package magicvrmemory.test;

import it.unimi.dsi.fastutil.objects.Object2ByteLinkedOpenHashMap;
import java.lang.reflect.Field;
import java.util.ArrayList;
import java.util.List;
import java.util.Random;
import java.util.stream.IntStream;
import magicvrmemory.patch.FaceKeyProbe;
import net.minecraft.core.Direction;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.state.BlockState;
import sun.misc.Unsafe;

/** Compares the probe with real BlockStatePairKey lookups, in the caches of both callers. */
public final class FaceKeyTest {
    private static final Field FIRST = field("first");
    private static final Field SECOND = field("second");
    private static final Field DIRECTION = field("direction");

    public static void main(String[] args) throws Exception {
        Field unsafeField = Unsafe.class.getDeclaredField("theUnsafe");
        unsafeField.setAccessible(true);
        Unsafe unsafe = (Unsafe) unsafeField.get(null);
        // BlockState refuses to load before the game has started; no registry content is needed here.
        Field started = Class.forName("net.minecraft.server.Bootstrap").getDeclaredField("isBootstrapped");
        started.setAccessible(true);
        started.setBoolean(null, true);
        BlockState[] states = new BlockState[40];
        for (int i = 0; i < states.length; i++) {
            states[i] = (BlockState) unsafe.allocateInstance(BlockState.class);
        }
        for (int limit : new int[] {200, 2048}) {
            long wrong = IntStream.range(0, 16).parallel().filter(seed -> !sameCache(states, limit, seed)).count();
            if (wrong != 0) {
                System.out.println("FAIL " + wrong + " caches differ, limit " + limit);
                System.exit(1);
            }
        }
        System.out.println("PASS same answers, same order, same evictions");
    }

    private static boolean sameCache(BlockState[] states, int limit, int seed) {
        Object2ByteLinkedOpenHashMap<Block.BlockStatePairKey> original = cache(limit);
        Object2ByteLinkedOpenHashMap<Block.BlockStatePairKey> patched = cache(limit);
        FaceKeyProbe probe = new FaceKeyProbe(FaceKeyTest::matches);
        Random random = new Random(seed);
        int hits = 0;
        int evictions = 0;
        for (int i = 0; i < 60_000; i++) {
            // Squaring favours some states, so that both hits and evictions happen.
            BlockState first = states[(int) (Math.pow(random.nextDouble(), 2) * states.length)];
            BlockState second = states[(int) (Math.pow(random.nextDouble(), 2) * states.length)];
            Direction direction = Direction.values()[random.nextInt(6)];
            Block.BlockStatePairKey key = new Block.BlockStatePairKey(first, second, direction);
            byte expected = original.getAndMoveToFirst(key);
            if (probe.find(patched, first, second, direction) != expected) {
                return false;
            }
            if (expected != 127) {
                hits++;
                continue;
            }
            byte answer = (byte) random.nextInt(2);
            if (original.size() == limit) {
                evictions++;
                original.removeLastByte();
                patched.removeLastByte();
            }
            original.putAndMoveToFirst(key, answer);
            patched.putAndMoveToFirst(new Block.BlockStatePairKey(first, second, direction), answer);
        }
        List<Object> originalKeys = new ArrayList<>(original.keySet());
        List<Object> patchedKeys = new ArrayList<>(patched.keySet());
        return hits > 1000 && evictions > 1000 && originalKeys.equals(patchedKeys)
                && patchedKeys.stream().allMatch(Block.BlockStatePairKey.class::isInstance);
    }

    private static Object2ByteLinkedOpenHashMap<Block.BlockStatePairKey> cache(int limit) {
        Object2ByteLinkedOpenHashMap<Block.BlockStatePairKey> cache = new Object2ByteLinkedOpenHashMap<>(limit, 0.25F);
        cache.defaultReturnValue((byte) 127);
        return cache;
    }

    private static boolean matches(Object stored, BlockState first, BlockState second, Direction direction) {
        try {
            return FIRST.get(stored) == first && SECOND.get(stored) == second && DIRECTION.get(stored) == direction;
        } catch (IllegalAccessException e) {
            throw new AssertionError(e);
        }
    }

    private static Field field(String name) {
        try {
            Field field = Block.BlockStatePairKey.class.getDeclaredField(name);
            field.setAccessible(true);
            return field;
        } catch (NoSuchFieldException e) {
            throw new AssertionError(e);
        }
    }
}
