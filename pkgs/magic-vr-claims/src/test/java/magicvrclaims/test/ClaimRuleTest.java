package magicvrclaims.test;

import java.util.UUID;
import magicvrclaims.claim.ClaimRule;
import magicvrclaims.claim.ClaimRule.EditMode;

public final class ClaimRuleTest {
    private static final UUID MINE = new UUID(0, 1);
    private static final UUID THEIRS = new UUID(0, 2);

    public static void main(String[] args) {
        for (EditMode mode : EditMode.values()) {
            check(true, null, null, mode, false, "wilderness to wilderness");
            check(true, MINE, null, mode, false, "claim to wilderness");
            check(true, MINE, MINE, mode, false, "inside one team's claims");
            check(mode == EditMode.PUBLIC, null, THEIRS, mode, true, "wilderness to claim");
            check(mode == EditMode.PUBLIC, MINE, THEIRS, mode, false, "claim to a stranger's claim");
            check(mode != EditMode.PRIVATE, MINE, THEIRS, mode, true, "claim to an ally's claim");
        }
    }

    private static void check(boolean want, UUID source, UUID target, EditMode mode, boolean ally, String name) {
        if (ClaimRule.mayAffect(source, target, mode, () -> ally) != want) {
            throw new AssertionError(name + " with " + mode + " should be " + want);
        }
    }
}
