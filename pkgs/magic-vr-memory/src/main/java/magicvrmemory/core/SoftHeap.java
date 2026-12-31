package magicvrmemory.core;

import com.sun.management.HotSpotDiagnosticMXBean;
import java.lang.management.ManagementFactory;
import java.util.OptionalLong;

/**
 * Raises ZGC's soft heap limit while a singleplayer world runs, then puts it back.
 * The limit in the JVM arguments suits a client on a server. A singleplayer client also runs the
 * server, keeps more alive than that limit, and would collect garbage without a break.
 */
public final class SoftHeap {
    /** Room left under -Xmx, so ZGC starts collecting before allocations have to wait. */
    static final long HEADROOM_BYTES = 1L << 30;
    private static final String FLAG = "SoftMaxHeapSize";

    private static long original = -1;

    private SoftHeap() {
    }

    /** Empty when there is nothing to raise: no soft limit was set, or it is already high enough. */
    public static OptionalLong raisedLimit(long softBytes, long maxBytes) {
        long target = maxBytes - HEADROOM_BYTES;
        return softBytes > 0 && softBytes < target ? OptionalLong.of(target) : OptionalLong.empty();
    }

    /** Returns the new limit, or empty when it was left alone. */
    public static synchronized OptionalLong raise() {
        HotSpotDiagnosticMXBean vm = ManagementFactory.getPlatformMXBean(HotSpotDiagnosticMXBean.class);
        if (vm == null || !Boolean.parseBoolean(vm.getVMOption("UseZGC").getValue())) {
            return OptionalLong.empty();
        }
        long soft = Long.parseLong(vm.getVMOption(FLAG).getValue());
        long max = Long.parseLong(vm.getVMOption("MaxHeapSize").getValue());
        OptionalLong raised = raisedLimit(soft, max);
        if (raised.isPresent()) {
            vm.setVMOption(FLAG, Long.toString(raised.getAsLong()));
            original = soft;
        }
        return raised;
    }

    /** Returns the limit put back, or empty when raise() had changed nothing. */
    public static synchronized OptionalLong restore() {
        if (original < 0) {
            return OptionalLong.empty();
        }
        long value = original;
        ManagementFactory.getPlatformMXBean(HotSpotDiagnosticMXBean.class).setVMOption(FLAG, Long.toString(value));
        original = -1;
        return OptionalLong.of(value);
    }
}
