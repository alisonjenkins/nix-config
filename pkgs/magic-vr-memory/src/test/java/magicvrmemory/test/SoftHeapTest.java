package magicvrmemory.test;

import static magicvrmemory.test.Checks.check;

import com.sun.management.HotSpotDiagnosticMXBean;
import java.lang.management.ManagementFactory;
import java.util.OptionalLong;
import magicvrmemory.core.SoftHeap;

/** Plain main runner. args[0] is what this JVM's flags should lead to: "pack", "byhand" or "untouched". */
public final class SoftHeapTest {
    private static final long GIB = 1L << 30;
    private static final long MIB = 1L << 20;

    public static void main(String[] args) {
        check("soft heap: raised to 1 GiB under the maximum",
                SoftHeap.raisedLimit(4 * GIB, 7 * GIB).equals(OptionalLong.of(6 * GIB)));
        check("soft heap: not set means left alone", SoftHeap.raisedLimit(7 * GIB, 7 * GIB).isEmpty());
        check("soft heap: never lowered", SoftHeap.raisedLimit(4 * GIB, 5 * GIB).isEmpty());
        check("soft heap: zero means left alone", SoftHeap.raisedLimit(0, 7 * GIB).isEmpty());

        long pack = 3584L << 20;
        check("soft heap: an 8 GB PC keeps the pack's limit", SoftHeap.limitForRam(pack, 7 * GIB, 8 * GIB).isEmpty());
        check("soft heap: so does a PC sold as 8 GB that reports a little more or less",
                SoftHeap.limitForRam(pack, 7 * GIB, 8 * GIB - 300 * MIB).isEmpty()
                        && SoftHeap.limitForRam(pack, 7 * GIB, 11 * GIB).isEmpty());
        check("soft heap: a 12 GB PC keeps the pack's limit", SoftHeap.limitForRam(pack, 7 * GIB, 12 * GIB).isEmpty());
        check("soft heap: so does any PC that reports less than 15 GiB",
                SoftHeap.limitForRam(pack, 7 * GIB, 15 * GIB - 1).isEmpty());
        check("soft heap: 16 GB gets 4.5 GiB, also when it reports a little less",
                SoftHeap.limitForRam(pack, 7 * GIB, 16 * GIB).equals(OptionalLong.of(4608 * MIB))
                        && SoftHeap.limitForRam(pack, 7 * GIB, 15 * GIB).equals(OptionalLong.of(4608 * MIB)));
        check("soft heap: just under 23 GiB still gets 4.5 GiB", SoftHeap.limitForRam(pack, 7 * GIB, 23 * GIB - 1)
                .equals(OptionalLong.of(4608 * MIB)));
        check("soft heap: 24 GB gets 6 GiB, also when it reports a little less",
                SoftHeap.limitForRam(pack, 7 * GIB, 23 * GIB).equals(OptionalLong.of(6 * GIB)));
        check("soft heap: 32 GB gets 6 GiB", SoftHeap.limitForRam(pack, 7 * GIB, 32 * GIB - GIB)
                .equals(OptionalLong.of(6 * GIB)));
        check("soft heap: always 1 GiB under the maximum", SoftHeap.limitForRam(pack, 5 * GIB, 64 * GIB)
                .equals(OptionalLong.of(4 * GIB)));
        check("soft heap: unknown RAM keeps the pack's limit", SoftHeap.limitForRam(pack, 7 * GIB, 0).isEmpty()
                && SoftHeap.limitForRam(pack, 7 * GIB, -1).isEmpty());
        check("soft heap: a higher limit set by hand is kept", SoftHeap.limitForRam(5 * GIB, 8 * GIB, 32 * GIB).isEmpty());
        check("soft heap: a lower limit set by hand is kept", SoftHeap.limitForRam(3 * GIB, 7 * GIB, 32 * GIB).isEmpty());
        check("soft heap: a maximum under 4.5 GiB keeps the pack's limit",
                SoftHeap.limitForRam(pack, 4608 * MIB, 32 * GIB).isEmpty()
                        && SoftHeap.limitForRam(pack, 3 * GIB, 32 * GIB).isEmpty());
        reportedRam(pack);
        check("soft heap: no limit set means left alone at any RAM",
                SoftHeap.limitForRam(7 * GIB, 7 * GIB, 64 * GIB).isEmpty());
        check("soft heap: this PC's RAM can be read", SoftHeap.ramBytes() > GIB);

        long before = limit();
        check("soft heap: restore before raise does nothing", SoftHeap.restore().isEmpty() && limit() == before);
        OptionalLong raised = SoftHeap.raise();
        if (!args[0].equals("untouched")) {
            check("soft heap: the JVM took the new limit", raised.isPresent() && limit() == raised.getAsLong()
                    && limit() > before);
            check("soft heap: a second raise does nothing", SoftHeap.raise().isEmpty());
            check("soft heap: the JVM took the old limit back",
                    SoftHeap.restore().equals(OptionalLong.of(before)) && limit() == before);
            OptionalLong fitted = SoftHeap.fitToRam(16 * GIB);
            if (args[0].equals("pack")) {
                check("soft heap: fitted to a 16 GB PC", fitted.equals(OptionalLong.of(4608 * MIB))
                        && limit() == 4608 * MIB);
                check("soft heap: a world still raises it", SoftHeap.raise().equals(OptionalLong.of(6 * GIB)));
                check("soft heap: leaving the world goes back to the fitted limit",
                        SoftHeap.restore().equals(fitted) && limit() == 4608 * MIB);
            } else {
                check("soft heap: this JVM's own limit is kept", fitted.isEmpty() && limit() == before);
            }
        } else {
            check("soft heap: this JVM is left alone",
                    raised.isEmpty() && SoftHeap.fitToRam(64 * GIB).isEmpty() && limit() == before);
        }
        Checks.finish();
    }

    /**
     * Typical totals in MiB. macOS reports what is fitted. Windows leaves out memory reserved for hardware,
     * such as an integrated GPU, and Linux also leaves out what its kernel takes at boot.
     */
    private static void reportedRam(long pack) {
        long keep = pack / MIB;
        long[][] machines = {
            // reported, expected limit
            {8192, keep}, {8110, keep}, {7628, keep}, {5980, keep},      // 8 GB: macOS, Windows, Linux, 2 GB for the GPU
            {12200, keep}, {11830, keep},                                // 12 GB: Windows, Linux
            {16384, 4608}, {16310, 4608}, {15870, 4608}, {15390, 4608},  // 16 GB: macOS, Windows, 512 MB for the GPU, Linux
            {14170, keep}, {13260, keep},                                // 16 GB: 2 GB for the GPU, on Windows and Linux
            {24576, 6144}, {24500, 6144}, {23880, 6144},                 // 24 GB: macOS, Windows, Linux
            {22430, 4608},                                               // 24 GB: 2 GB for the GPU
            {32768, 6144}, {32690, 6144}, {31980, 6144}, {28000, 6144},  // 32 GB: macOS, Windows, Linux, 4 GB for the GPU
        };
        for (long[] machine : machines) {
            long limit = SoftHeap.limitForRam(pack, 7 * GIB, machine[0] * MIB).orElse(pack) / MIB;
            check("soft heap: " + machine[0] + " MiB reported should get " + machine[1] + " MiB, got " + limit,
                    limit == machine[1]);
        }
    }

    private static long limit() {
        return Long.parseLong(ManagementFactory.getPlatformMXBean(HotSpotDiagnosticMXBean.class)
                .getVMOption("SoftMaxHeapSize").getValue());
    }
}
