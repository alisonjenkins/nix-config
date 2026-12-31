package magicvrmemory.test;

import static magicvrmemory.test.Checks.check;

import com.sun.management.HotSpotDiagnosticMXBean;
import java.lang.management.ManagementFactory;
import java.util.OptionalLong;
import magicvrmemory.core.SoftHeap;

/** Plain main runner. args[0] is what this JVM's flags should lead to: "raised" or "untouched". */
public final class SoftHeapTest {
    private static final long GIB = 1L << 30;

    public static void main(String[] args) {
        check("soft heap: raised to 1 GiB under the maximum",
                SoftHeap.raisedLimit(4 * GIB, 7 * GIB).equals(OptionalLong.of(6 * GIB)));
        check("soft heap: not set means left alone", SoftHeap.raisedLimit(7 * GIB, 7 * GIB).isEmpty());
        check("soft heap: never lowered", SoftHeap.raisedLimit(4 * GIB, 5 * GIB).isEmpty());
        check("soft heap: zero means left alone", SoftHeap.raisedLimit(0, 7 * GIB).isEmpty());

        long before = limit();
        check("soft heap: restore before raise does nothing", SoftHeap.restore().isEmpty() && limit() == before);
        OptionalLong raised = SoftHeap.raise();
        if (args[0].equals("raised")) {
            check("soft heap: the JVM took the new limit", raised.isPresent() && limit() == raised.getAsLong()
                    && limit() > before);
            check("soft heap: a second raise does nothing", SoftHeap.raise().isEmpty());
            check("soft heap: the JVM took the old limit back",
                    SoftHeap.restore().equals(OptionalLong.of(before)) && limit() == before);
        } else {
            check("soft heap: this JVM is left alone", raised.isEmpty() && limit() == before);
        }
        Checks.finish();
    }

    private static long limit() {
        return Long.parseLong(ManagementFactory.getPlatformMXBean(HotSpotDiagnosticMXBean.class)
                .getVMOption("SoftMaxHeapSize").getValue());
    }
}
