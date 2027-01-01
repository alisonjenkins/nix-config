package magicvrmemory.test;

import static magicvrmemory.test.Checks.check;

import java.util.List;
import java.util.concurrent.Callable;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.stream.IntStream;
import magicvrmemory.core.SmallGrid;

/** The grid must return the position that was asked for, and the same object each time. */
public final class SmallGridTest {
    private static final int SIDE = 9;

    private record Pos(int x, int y, int z) {
    }

    public static void main(String[] args) throws Exception {
        AtomicInteger made = new AtomicInteger();
        SmallGrid<Pos> grid = new SmallGrid<>(SIDE, (x, y, z) -> {
            made.incrementAndGet();
            return new Pos(x, y, z);
        });
        boolean right = true;
        for (int round = 0; round < 2; round++) {
            for (int x = -2; x < SIDE + 2; x++) {
                for (int y = -2; y < SIDE + 2; y++) {
                    for (int z = -2; z < SIDE + 2; z++) {
                        right &= grid.at(x, y, z).equals(new Pos(x, y, z));
                    }
                }
            }
        }
        check("grid: every position is the one asked for, inside and outside", right);
        int inside = SIDE * SIDE * SIDE;
        int outside = (SIDE + 4) * (SIDE + 4) * (SIDE + 4) - inside;
        check("grid: inside made once, outside made each time", made.get() == inside + 2 * outside);
        check("grid: last cell is shared", grid.at(8, 8, 8) == grid.at(8, 8, 8));
        check("grid: far values do not wrap into the grid",
                grid.at(Integer.MAX_VALUE, 1, 1).equals(new Pos(Integer.MAX_VALUE, 1, 1))
                        && grid.at(Integer.MIN_VALUE, 1, 1).equals(new Pos(Integer.MIN_VALUE, 1, 1)));
        check("grid: threads get the same objects", threadsAgree());
        Checks.finish();
    }

    private static boolean threadsAgree() throws Exception {
        SmallGrid<Pos> grid = new SmallGrid<>(SIDE, Pos::new);
        Callable<List<Pos>> readAll = () -> IntStream.range(0, SIDE * SIDE * SIDE)
                .mapToObj(i -> grid.at(i / (SIDE * SIDE), i / SIDE % SIDE, i % SIDE)).toList();
        ExecutorService threads = Executors.newFixedThreadPool(8);
        try {
            List<Future<List<Pos>>> answers = threads.invokeAll(java.util.Collections.nCopies(8, readAll));
            List<Pos> first = answers.get(0).get();
            boolean same = true;
            for (Future<List<Pos>> answer : answers) {
                for (int i = 0; i < first.size(); i++) {
                    same &= answer.get().get(i) == first.get(i);
                }
            }
            return same;
        } finally {
            threads.shutdown();
        }
    }
}
