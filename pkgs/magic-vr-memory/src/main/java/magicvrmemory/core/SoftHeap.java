package magicvrmemory.core;

import com.sun.management.HotSpotDiagnosticMXBean;
import com.sun.management.OperatingSystemMXBean;
import java.lang.management.ManagementFactory;
import java.util.OptionalLong;

/**
 * Raises ZGC's soft heap limit where there is memory to spare: ZGC collects about half as often
 * with twice the free room under that limit.
 * The limit in the JVM arguments suits a client on a server on a PC with 8 GB. fitToRam() raises it
 * once at start on a PC with 16 GB or more. raise() and restore() do so while a singleplayer world runs, which
 * keeps more alive than the arguments' limit.
 */
public final class SoftHeap {
    /** Room left under -Xmx, so ZGC starts collecting before allocations have to wait. */
    static final long HEADROOM_BYTES = 1L << 30;
    /** The limit in the pack's JVM arguments. A different one was set by hand, so fitToRam() keeps it. */
    static final long PACK_LIMIT_BYTES = 3584L << 20;
    private static final String FLAG = "SoftMaxHeapSize";
    private static final long GIB = 1L << 30;
    /** Smallest RAM, then the limit it gets. The RAM sits 1 GiB below 16 and 24 GB: PCs report less than is fitted. */
    private static final long[][] TIERS = {
        {23 * GIB, 6 * GIB},
        {15 * GIB, 4 * GIB + GIB / 2},
    };

    private static long original = -1;

    private SoftHeap() {
    }

    /** Empty when there is nothing to raise: no soft limit was set, or it is already high enough. */
    public static OptionalLong raisedLimit(long softBytes, long maxBytes) {
        long target = maxBytes - HEADROOM_BYTES;
        return softBytes > 0 && softBytes < target ? OptionalLong.of(target) : OptionalLong.empty();
    }

    /** Empty when the limit should stay: little or unknown RAM, a limit that isn't the pack's, or a small maximum. */
    public static OptionalLong limitForRam(long softBytes, long maxBytes, long ramBytes) {
        if (softBytes != PACK_LIMIT_BYTES) {
            return OptionalLong.empty();
        }
        for (long[] tier : TIERS) {
            if (ramBytes >= tier[0]) {
                OptionalLong ceiling = raisedLimit(softBytes, maxBytes);
                long target = Math.min(tier[1], ceiling.orElse(softBytes));
                return target > softBytes ? OptionalLong.of(target) : OptionalLong.empty();
            }
        }
        return OptionalLong.empty();
    }

    /** The PC's RAM, or a container's limit. 0 when it can't be read. */
    public static long ramBytes() {
        OperatingSystemMXBean os = ManagementFactory.getPlatformMXBean(OperatingSystemMXBean.class);
        return os == null ? 0 : os.getTotalMemorySize();
    }

    /** Raises the limit for good on a PC with enough RAM. Empty when it was left alone. */
    public static synchronized OptionalLong fitToRam(long ramBytes) {
        return set((soft, max) -> limitForRam(soft, max, ramBytes));
    }

    /** Returns the new limit, or empty when it was left alone. */
    public static synchronized OptionalLong raise() {
        return set((soft, max) -> {
            OptionalLong raised = raisedLimit(soft, max);
            if (raised.isPresent()) {
                original = soft;
            }
            return raised;
        });
    }

    private interface Choice {
        OptionalLong limit(long softBytes, long maxBytes);
    }

    private static OptionalLong set(Choice choice) {
        HotSpotDiagnosticMXBean vm = ManagementFactory.getPlatformMXBean(HotSpotDiagnosticMXBean.class);
        if (vm == null || !Boolean.parseBoolean(vm.getVMOption("UseZGC").getValue())) {
            return OptionalLong.empty();
        }
        long soft = Long.parseLong(vm.getVMOption(FLAG).getValue());
        long max = Long.parseLong(vm.getVMOption("MaxHeapSize").getValue());
        OptionalLong chosen = choice.limit(soft, max);
        chosen.ifPresent(bytes -> vm.setVMOption(FLAG, Long.toString(bytes)));
        return chosen;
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
