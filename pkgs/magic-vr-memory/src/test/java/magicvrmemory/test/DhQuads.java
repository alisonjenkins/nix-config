package magicvrmemory.test;

import com.seibel.distanthorizons.core.dataObjects.render.bufferBuilding.BufferQuad;
import com.seibel.distanthorizons.core.enums.EDhDirection;
import java.lang.reflect.Field;
import java.lang.reflect.Modifier;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;
import java.util.Random;
import java.util.stream.IntStream;

/** Makes and compares Distant Horizons' own quads. */
final class DhQuads {
    private DhQuads() {
    }

    static boolean sameFields(List<BufferQuad> a, List<BufferQuad> b) {
        return a.size() == b.size() && IntStream.range(0, a.size()).allMatch(i -> sameFields(a.get(i), b.get(i)));
    }

    static boolean sameFields(BufferQuad a, BufferQuad b) {
        try {
            for (Field field : BufferQuad.class.getFields()) {
                if (!Modifier.isStatic(field.getModifiers()) && !Objects.equals(field.get(a), field.get(b))) {
                    return false;
                }
            }
            return true;
        } catch (IllegalAccessException e) {
            throw new AssertionError(e);
        }
    }

    static ArrayList<BufferQuad> quads(Random random, int count, EDhDirection face) {
        ArrayList<BufferQuad> quads = new ArrayList<>();
        for (int i = 0; i < count; i++) {
            BufferQuad quad = new BufferQuad();
            fill(random, quad, face);
            quads.add(quad);
        }
        return quads;
    }

    /** Small quads on a small grid, so that many touch and share a colour. */
    static void fill(Random random, BufferQuad quad, EDhDirection face) {
        quad.set((short) random.nextInt(64), (short) random.nextInt(3), (short) random.nextInt(64), (short) 1, (short) 1,
                random.nextInt(20) == 0 ? 0xFF00FF00 : 0xFF0000FF, (short) 0, (byte) 1, 1, (byte) 15, (byte) 0, face);
    }
}
