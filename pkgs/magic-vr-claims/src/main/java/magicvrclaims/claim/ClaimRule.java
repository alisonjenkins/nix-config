package magicvrclaims.claim;

import java.util.UUID;
import java.util.function.BooleanSupplier;

/** Whether something without a player may change a block, going by the two claims. Free of game classes. */
public final class ClaimRule {
    public enum EditMode { PRIVATE, ALLIES, PUBLIC }

    private ClaimRule() {
    }

    /**
     * @param sourceTeam    team whose claim the source stands in, null in the wilderness
     * @param targetTeam    team whose claim the changed block is in, null in the wilderness
     * @param targetMode    the target claim's block edit mode
     * @param sourceIsAlly  whether the target team counts the source team as an ally
     */
    public static boolean mayAffect(UUID sourceTeam, UUID targetTeam, EditMode targetMode, BooleanSupplier sourceIsAlly) {
        if (targetTeam == null || targetTeam.equals(sourceTeam) || targetMode == EditMode.PUBLIC) {
            return true;
        }
        return sourceTeam != null && targetMode == EditMode.ALLIES && sourceIsAlly.getAsBoolean();
    }
}
