package magicvrclaims.claim;

import dev.ftb.mods.ftbchunks.FTBChunksWorldConfig;
import dev.ftb.mods.ftbchunks.api.ChunkTeamData;
import dev.ftb.mods.ftbchunks.api.ClaimedChunk;
import dev.ftb.mods.ftbchunks.api.ClaimedChunkManager;
import dev.ftb.mods.ftbchunks.api.FTBChunksAPI;
import dev.ftb.mods.ftbchunks.api.FTBChunksProperties;
import dev.ftb.mods.ftbchunks.api.Protection;
import dev.ftb.mods.ftblibrary.math.ChunkDimPos;
import dev.ftb.mods.ftbteams.api.Team;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import net.minecraft.core.BlockPos;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.entity.Entity;
import net.minecraft.world.level.Level;
import org.apache.logging.log4j.LogManager;
import org.apache.logging.log4j.Logger;

/** Asks FTB Chunks. If FTB Chunks fails, warns once and allows the change, so a server never crashes here. */
public final class Claims {
    private static final Logger LOG = LogManager.getLogger("magicvrclaims");
    private static final Set<String> WARNED = ConcurrentHashMap.newKeySet();

    private Claims() {
    }

    /** For a block change by a player: the same question FTB Chunks asks when that player breaks or places a block. */
    public static boolean mayEdit(Entity actor, BlockPos pos) {
        try {
            ClaimedChunkManager manager = manager();
            return manager == null
                    || !manager.shouldPreventInteraction(actor, InteractionHand.MAIN_HAND, pos, Protection.EDIT_BLOCK, null);
        } catch (Exception | LinkageError e) {
            warnOnce("player check", e);
            return true;
        }
    }

    /** For a block change without a player: the source has the rights of the claim it stands in. */
    public static boolean mayAffect(Level level, BlockPos source, BlockPos target) {
        try {
            ClaimedChunkManager manager = manager();
            if (manager == null) {
                return true;
            }
            ClaimedChunk targetClaim = manager.getChunk(new ChunkDimPos(level, target));
            if (targetClaim == null || protectionDisabled()) {
                return true;
            }
            ClaimedChunk sourceClaim = manager.getChunk(new ChunkDimPos(level, source));
            ChunkTeamData targetTeam = targetClaim.getTeamData();
            UUID sourceTeam = sourceClaim == null ? null : sourceClaim.getTeamData().getTeam().getId();
            return ClaimRule.mayAffect(sourceTeam, targetTeam.getTeam().getId(), editMode(targetTeam),
                    () -> targetTeam.isAlly(owner(sourceClaim.getTeamData().getTeam())));
        } catch (Exception | LinkageError e) {
            warnOnce("claim check", e);
            return true;
        }
    }

    private static ClaimedChunkManager manager() {
        FTBChunksAPI.API api = FTBChunksAPI.api();
        return api.isManagerLoaded() ? api.getManager() : null;
    }

    /** A solo player's team reports an empty owner; its own id is the player's id. */
    private static UUID owner(Team team) {
        return team.isPlayerTeam() ? team.getId() : team.getOwner();
    }

    private static ClaimRule.EditMode editMode(ChunkTeamData team) {
        return switch (team.getTeam().getProperty(FTBChunksProperties.BLOCK_EDIT_MODE)) {
            case PUBLIC -> ClaimRule.EditMode.PUBLIC;
            case ALLIES -> ClaimRule.EditMode.ALLIES;
            case PRIVATE -> ClaimRule.EditMode.PRIVATE;
        };
    }

    /** The server-wide off switch is not in FTB Chunks' API, so a move of this class must not stop the claim check. */
    private static boolean protectionDisabled() {
        try {
            return FTBChunksWorldConfig.DISABLE_PROTECTION.get();
        } catch (LinkageError e) {
            warnOnce("disable_protection setting", e);
            return false;
        }
    }

    private static void warnOnce(String what, Throwable e) {
        if (WARNED.add(what)) {
            LOG.warn("magicvrclaims: the FTB Chunks {} failed, so some Thaumaturgic Tinkerer items may ignore claims", what, e);
        }
    }
}
