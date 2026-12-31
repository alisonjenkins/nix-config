package magicvrmemory.ftb;

import java.util.Arrays;

/**
 * The square colour grids that FTB Chunks fills for every map region it draws. A region needs one grid per kind of
 * colour until it is finished, so each thread keeps one grid per kind.
 */
public final class MapGrids {
    private static final int KINDS = 3;
    private static final ThreadLocal<MapGrids> LOCAL = ThreadLocal.withInitial(MapGrids::new);

    private final Object[] kinds = new Object[KINDS];
    private final int[][][] grids = new int[KINDS][][];

    private MapGrids() {
    }

    /** Same result as {@code new int[rows][columns]}, valid until this thread asks for the same kind again. */
    public static int[][] zeroed(int rows, int columns, Object kind) {
        return LOCAL.get().get(rows, columns, kind);
    }

    private int[][] get(int rows, int columns, Object kind) {
        for (int i = 0; i < KINDS; i++) {
            if (this.kinds[i] == null) {
                this.kinds[i] = kind;
            }
            if (this.kinds[i] == kind) {
                int[][] grid = this.grids[i];
                if (grid == null || grid.length != rows || rows == 0 || grid[0].length != columns) {
                    return this.grids[i] = new int[rows][columns];
                }
                for (int[] row : grid) {
                    Arrays.fill(row, 0);
                }
                return grid;
            }
        }
        return new int[rows][columns];
    }
}
