package magicvrclaims.claim;

import net.minecraft.core.BlockPos;
import net.minecraft.network.protocol.game.ClientboundBlockUpdatePacket;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.entity.player.Player;

/** Undoes what the client already showed for a change that the server then refused. */
public final class Refusal {
    private Refusal() {
    }

    /** Sends the block and the player's items again. Does nothing without a real player. */
    public static void resend(Player actor, BlockPos pos) {
        if (actor instanceof ServerPlayer player && player.connection != null) {
            player.connection.send(new ClientboundBlockUpdatePacket(pos, player.level().getBlockState(pos)));
            player.containerMenu.sendAllDataToRemote();
        }
    }
}
