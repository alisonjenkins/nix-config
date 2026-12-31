package magicvrmemory.core;

import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

/**
 * Chooses which loaded mixin classes may have their ClassNode tree dropped.
 * Mixin class names may use '/' or '.'; all comparisons use dotted names.
 */
public final class MixinTreePlan {
    private MixinTreePlan() {
    }

    /** One mixin class. superName is null when unknown. */
    public static final class Candidate {
        public final String name;
        public final String superName;
        public final List<String> targets;
        public final boolean accessor;

        public Candidate(String name, String superName, List<String> targets, boolean accessor) {
            this.name = dotted(name);
            this.superName = dotted(superName);
            List<String> dottedTargets = new ArrayList<>();
            if (targets != null) {
                for (String target : targets) {
                    dottedTargets.add(dotted(target));
                }
            }
            this.targets = dottedTargets;
            this.accessor = accessor;
        }
    }

    public static String dotted(String name) {
        return name == null ? null : name.replace('/', '.');
    }

    /**
     * Indices into mixins whose trees may be dropped. A mixin is kept when:
     * (no targets known), (a) any target is still unhandled, (b) it is an accessor,
     * or (c) it is a parent or a child in a mixin class hierarchy.
     */
    public static List<Integer> stubIndices(Set<String> unhandledTargets, List<Candidate> mixins) {
        Set<String> unhandled = new HashSet<>();
        for (String target : unhandledTargets) {
            unhandled.add(dotted(target));
        }
        Set<String> names = new HashSet<>();
        Set<String> superNames = new HashSet<>();
        for (Candidate mixin : mixins) {
            names.add(mixin.name);
            if (mixin.superName != null) {
                superNames.add(mixin.superName);
            }
        }
        List<Integer> out = new ArrayList<>();
        for (int i = 0; i < mixins.size(); i++) {
            Candidate mixin = mixins.get(i);
            if (mixin.targets.isEmpty()) {
                continue;
            }
            if (anyUnhandled(mixin, unhandled)) {
                continue;
            }
            if (mixin.accessor) {
                continue;
            }
            boolean isParent = superNames.contains(mixin.name);
            boolean isChild = mixin.superName != null && names.contains(mixin.superName);
            if (isParent || isChild) {
                continue;
            }
            out.add(i);
        }
        return out;
    }

    private static boolean anyUnhandled(Candidate mixin, Set<String> unhandled) {
        for (String target : mixin.targets) {
            if (unhandled.contains(target)) {
                return true;
            }
        }
        return false;
    }
}
