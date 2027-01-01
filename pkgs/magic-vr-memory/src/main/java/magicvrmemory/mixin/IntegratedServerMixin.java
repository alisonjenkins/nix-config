package magicvrmemory.mixin;

import magicvrmemory.patch.SoftHeapPatch;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfoReturnable;

/** softHeap: a singleplayer world is starting or has stopped. */
@Mixin(targets = "net.minecraft.client.server.IntegratedServer")
abstract class IntegratedServerMixin {
    @Inject(method = "initServer", at = @At("HEAD"), require = 0)
    private void magicvrmemory$onStart(CallbackInfoReturnable<Boolean> cir) {
        SoftHeapPatch.onServerStart();
    }

    @Inject(method = "stopServer", at = @At("TAIL"), require = 0)
    private void magicvrmemory$onStop(CallbackInfo ci) {
        SoftHeapPatch.onServerStop();
    }
}
