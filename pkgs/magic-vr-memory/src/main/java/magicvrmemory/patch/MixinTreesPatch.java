package magicvrmemory.patch;

import java.util.ArrayList;
import java.util.Collection;
import java.util.HashSet;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import magicvrmemory.core.MixinTreePlan;
import magicvrmemory.core.Names;
import magicvrmemory.core.Trusted;
import org.apache.logging.log4j.LogManager;
import org.apache.logging.log4j.Logger;
import org.objectweb.asm.tree.ClassNode;

/**
 * Drops the ClassNode trees of mixins that can never be applied again.
 * Runs once, at title screen. Uses no audit and clears no ClassInfo.
 */
public final class MixinTreesPatch {
    private static final Logger LOG = LogManager.getLogger("magicvrmemory");

    private MixinTreesPatch() {
    }

    public static void run() throws ReflectiveOperationException {
        Map<?, ?> configs = (Map<?, ?>) Trusted.readStatic(
                Class.forName(Names.MIXIN_CONFIG), Names.MIXIN_CONFIG_ALL_FIELD);
        Set<String> unhandled = new HashSet<>();
        Map<Object, Object> infoToState = new IdentityHashMap<>();
        if (configs != null) {
            for (Object config : configs.values()) {
                Object mixinConfig = invoke(Names.MIXIN_CONFIG, Names.MIXIN_CONFIG_GET, config);
                if (mixinConfig == null) {
                    continue;
                }
                unhandled.addAll(stringSet(invoke(Names.MIXIN_CONFIG_CLASS, Names.MIXIN_CONFIG_UNHANDLED, mixinConfig)));
                Map<?, ?> mapping = (Map<?, ?>) Trusted.read(
                        Class.forName(Names.MIXIN_CONFIG_CLASS), Names.MIXIN_CONFIG_MAPPING_FIELD, mixinConfig);
                for (Object list : mapping.values()) {
                    for (Object info : (Collection<?>) list) {
                        infoToState.putIfAbsent(info, null);
                    }
                }
            }
        }

        List<Object> states = new ArrayList<>();
        List<ClassNode> nodes = new ArrayList<>();
        List<MixinTreePlan.Candidate> candidates = new ArrayList<>();
        for (Object info : infoToState.keySet()) {
            try {
                Object state = invoke(Names.MIXIN_INFO, Names.MIXIN_INFO_GET_STATE, info);
                if (state == null) {
                    continue;
                }
                ClassNode node = (ClassNode) invoke(Names.MIXIN_STATE, Names.MIXIN_STATE_GET_CLASS_NODE, state);
                if (node == null) {
                    continue;
                }
                List<String> targets = stringList(invoke(Names.MIXIN_INFO, Names.MIXIN_INFO_GET_TARGETS, info));
                boolean accessor = (Boolean) invoke(Names.MIXIN_INFO, Names.MIXIN_INFO_IS_ACCESSOR, info);
                candidates.add(new MixinTreePlan.Candidate(node.name, node.superName, targets, accessor));
                states.add(state);
                nodes.add(node);
            } catch (ReflectiveOperationException | RuntimeException e) {
                LOG.warn("mixinTrees: skipped one mixin (kept whole): {}", e.toString());
            }
        }

        int stubbed = 0;
        for (int index : MixinTreePlan.stubIndices(unhandled, candidates)) {
            ClassNode node = nodes.get(index);
            try {
                ClassNode stub = new ClassNode();
                stub.version = node.version;
                stub.access = node.access;
                stub.name = node.name;
                stub.superName = node.superName;
                Trusted.write(Class.forName(Names.MIXIN_STATE), Names.MIXIN_STATE_CLASS_NODE_FIELD,
                        states.get(index), stub);
                stubbed++;
            } catch (ReflectiveOperationException | RuntimeException e) {
                LOG.warn("mixinTrees: could not stub {}: {}", node.name, e.toString());
            }
        }
        LOG.info("mixinTrees: stubbed {} of {} mixin classes (kept {}: unhandled target, accessor, or in a mixin hierarchy); "
                + "{} configs, {} unhandled targets",
                stubbed, candidates.size(), candidates.size() - stubbed,
                configs == null ? 0 : configs.size(), unhandled.size());
    }

    private static Object invoke(String className, String methodName, Object target)
            throws ReflectiveOperationException {
        return Trusted.invoke(Class.forName(className), methodName, target);
    }

    private static Set<String> stringSet(Object value) {
        Set<String> out = new HashSet<>();
        if (value != null) {
            for (Object o : (Collection<?>) value) {
                out.add((String) o);
            }
        }
        return out;
    }

    private static List<String> stringList(Object value) {
        List<String> out = new ArrayList<>();
        if (value != null) {
            for (Object o : (Collection<?>) value) {
                out.add((String) o);
            }
        }
        return out;
    }
}
