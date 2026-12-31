package magicvrmemory.jei;

import java.util.Collections;
import java.util.List;
import java.util.function.Predicate;

public final class GrindstoneBottoms {
    /** A list of only empty stacks becomes one shared copy. Any other element keeps the original list. */
    public static <S> List<S> sharedIfEmpty(List<S> bottom, S empty, Predicate<? super S> isEmpty) {
        for (S stack : bottom) {
            if (!isEmpty.test(stack)) {
                return bottom;
            }
        }
        return Collections.nCopies(bottom.size(), empty);
    }

    private GrindstoneBottoms() {
    }
}
