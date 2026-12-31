package magicvrmemory.gecko;

import it.unimi.dsi.fastutil.Hash;
import it.unimi.dsi.fastutil.longs.Long2ObjectOpenHashMap;
import it.unimi.dsi.fastutil.objects.ObjectArrayList;
import it.unimi.dsi.fastutil.objects.ObjectOpenCustomHashSet;
import java.util.ArrayList;
import java.util.List;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import software.bernie.geckolib.animation.Animation;
import software.bernie.geckolib.animation.keyframe.BoneAnimation;
import software.bernie.geckolib.animation.keyframe.Keyframe;
import software.bernie.geckolib.animation.keyframe.KeyframeStack;
import software.bernie.geckolib.loading.math.MathValue;
import software.bernie.geckolib.loading.math.value.Constant;
import software.bernie.geckolib.loading.object.BakedAnimations;

/**
 * Shares identical keyframes and constants within one baked animation file and trims its lists.
 * One instance per file, so it is thread safe and its tables die with the call.
 */
public final class AnimationDeduper {
    private static final Logger LOGGER = LoggerFactory.getLogger("magicvrmemory");
    private static final boolean VERIFY = Boolean.getBoolean("magicvrmemory.geckoVerify");

    private final Long2ObjectOpenHashMap<Constant> constants = new Long2ObjectOpenHashMap<>();
    private final ObjectOpenCustomHashSet<Keyframe<MathValue>> keyframes = new ObjectOpenCustomHashSet<>(new Strict());

    private AnimationDeduper() {}

    public static void dedup(BakedAnimations baked) {
        List<Object> before = VERIFY ? snapshot(baked) : null;
        AnimationDeduper deduper = new AnimationDeduper();
        for (Animation animation : baked.animations().values()) {
            for (BoneAnimation bone : animation.boneAnimations()) {
                deduper.stack(bone.rotationKeyFrames());
                deduper.stack(bone.positionKeyFrames());
                deduper.stack(bone.scaleKeyFrames());
            }
        }
        if (before != null) {
            verify(before, snapshot(baked), baked);
        }
    }

    private void stack(KeyframeStack<Keyframe<MathValue>> stack) {
        list(stack.xKeyframes());
        list(stack.yKeyframes());
        list(stack.zKeyframes());
    }

    private void list(List<Keyframe<MathValue>> list) {
        // GeckoLib bakes ObjectArrayLists. Anything else is left alone.
        if (!(list instanceof ObjectArrayList<Keyframe<MathValue>> array)) {
            return;
        }
        for (int i = 0; i < array.size(); i++) {
            array.set(i, keyframe(array.get(i)));
        }
        array.trim();
    }

    private Keyframe<MathValue> keyframe(Keyframe<MathValue> frame) {
        MathValue start = value(frame.startValue());
        MathValue end = value(frame.endValue());
        List<MathValue> args = args(frame.easingArgs());
        return keyframes.addOrGet(new Keyframe<>(frame.length(), start, end, frame.easingType(), args));
    }

    /** The x, y and z keyframes of one timestamp share their args list, so copy instead of editing. */
    private List<MathValue> args(List<MathValue> args) {
        if (args.isEmpty()) {
            return List.of();
        }
        ObjectArrayList<MathValue> copy = new ObjectArrayList<>(args.size());
        for (MathValue arg : args) {
            copy.add(value(arg));
        }
        return copy;
    }

    /** Only exact Constants are shared. Expressions keep their own identity. */
    private MathValue value(MathValue value) {
        if (value == null || value.getClass() != Constant.class) {
            return value;
        }
        Constant constant = (Constant) value;
        Constant first = constants.putIfAbsent(Double.doubleToRawLongBits(constant.value()), constant);
        return first != null ? first : constant;
    }

    /** Keyframe.equals only compares hash codes, so it must never be used to merge keyframes. */
    private static final class Strict implements Hash.Strategy<Keyframe<MathValue>> {
        @Override
        public int hashCode(Keyframe<MathValue> k) {
            int hash = Long.hashCode(Double.doubleToRawLongBits(k.length()));
            hash = 31 * hash + System.identityHashCode(k.startValue());
            hash = 31 * hash + System.identityHashCode(k.endValue());
            hash = 31 * hash + System.identityHashCode(k.easingType());
            for (MathValue arg : k.easingArgs()) {
                hash = 31 * hash + System.identityHashCode(arg);
            }
            return hash;
        }

        @Override
        public boolean equals(Keyframe<MathValue> a, Keyframe<MathValue> b) {
            if (a == null || b == null) {
                return a == b;
            }
            if (Double.doubleToRawLongBits(a.length()) != Double.doubleToRawLongBits(b.length())
                    || a.startValue() != b.startValue()
                    || a.endValue() != b.endValue()
                    || a.easingType() != b.easingType()
                    || a.easingArgs().size() != b.easingArgs().size()) {
                return false;
            }
            for (int i = 0; i < a.easingArgs().size(); i++) {
                if (a.easingArgs().get(i) != b.easingArgs().get(i)) {
                    return false;
                }
            }
            return true;
        }
    }

    // Verification only: -Dmagicvrmemory.geckoVerify=true

    private static List<Object> snapshot(BakedAnimations baked) {
        List<Object> out = new ArrayList<>();
        baked.animations().forEach((name, animation) -> {
            out.add(name);
            for (BoneAnimation bone : animation.boneAnimations()) {
                out.add(bone.boneName());
                for (KeyframeStack<Keyframe<MathValue>> stack :
                        List.of(bone.rotationKeyFrames(), bone.positionKeyFrames(), bone.scaleKeyFrames())) {
                    for (List<Keyframe<MathValue>> axis :
                            List.of(stack.xKeyframes(), stack.yKeyframes(), stack.zKeyframes())) {
                        out.add(axis.size());
                        for (Keyframe<MathValue> k : axis) {
                            out.add(Double.doubleToRawLongBits(k.length()));
                            out.add(print(k.startValue()));
                            out.add(print(k.endValue()));
                            out.add(k.easingType());
                            out.add(k.easingArgs().size());
                            k.easingArgs().forEach(arg -> out.add(print(arg)));
                        }
                    }
                }
            }
        });
        return out;
    }

    private static Object print(MathValue value) {
        return value != null && value.getClass() == Constant.class
                ? Double.doubleToRawLongBits(value.get())
                : value;
    }

    private static void verify(List<Object> before, List<Object> after, BakedAnimations baked) {
        boolean same = before.size() == after.size();
        for (int i = 0; same && i < before.size(); i++) {
            Object a = before.get(i);
            Object b = after.get(i);
            // Boxed numbers and names compare by value; expressions and easing types by identity.
            same = a instanceof Long || a instanceof Integer || a instanceof String ? a.equals(b) : a == b;
        }
        if (same) {
            LOGGER.info("verified {} animations, {} fields unchanged", baked.animations().size(), before.size());
        } else {
            LOGGER.error("MISMATCH after dedup in animations {}", baked.animations().keySet());
        }
    }
}
