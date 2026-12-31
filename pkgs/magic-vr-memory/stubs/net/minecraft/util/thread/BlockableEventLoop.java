// Compile-only stub: signatures only, never packaged.
package net.minecraft.util.thread;

public abstract class BlockableEventLoop<R extends java.lang.Runnable> implements net.minecraft.util.profiling.metrics.ProfilerMeasured, net.minecraft.util.thread.ProcessorHandle<R>, java.util.concurrent.Executor {
    protected BlockableEventLoop(java.lang.String arg0) { throw new AssertionError(); }
    public java.lang.String name() { throw new AssertionError(); }
    public void tell(R arg0) { throw new AssertionError(); }
    public void execute(java.lang.Runnable arg0) { throw new AssertionError(); }
    public java.util.List<net.minecraft.util.profiling.metrics.MetricSampler> profiledMetrics() { throw new AssertionError(); }
}
