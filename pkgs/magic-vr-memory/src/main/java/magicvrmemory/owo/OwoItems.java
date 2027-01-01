package magicvrmemory.owo;

import io.wispforest.owo.ext.OwoItem;
import java.io.IOException;
import java.io.InputStream;
import net.minecraft.core.component.DataComponentMap;
import net.minecraft.core.component.DataComponentPatch;
import net.minecraft.world.level.ItemLike;
import net.neoforged.fml.loading.FMLEnvironment;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassVisitor;
import org.objectweb.asm.MethodVisitor;
import org.objectweb.asm.Opcodes;

/** Knows which items compute extra components through owo-lib. */
public final class OwoItems {
    private static final ClassValue<Boolean> PLAIN = new ClassValue<>() {
        @Override
        protected Boolean computeValue(Class<?> type) {
            return derivesNothing(type, FMLEnvironment.dist.isDedicatedServer());
        }
    };

    private static final ClassValue<Boolean> NAMES_CLIENT_CLASS = new ClassValue<>() {
        @Override
        protected Boolean computeValue(Class<?> type) {
            return ownMethodsNameClientClass(type);
        }
    };

    private OwoItems() {
    }

    /** True when owo-lib's component wrapper would never do anything for this item. */
    public static boolean plain(ItemLike item) {
        return PLAIN.get(item.asItem().getClass());
    }

    /** False when unsure, so that the item keeps its wrapper. */
    public static boolean derivesNothing(Class<?> itemClass, boolean dedicatedServer) {
        // getMethod loads every class the item's public methods name; a server logs an error for each client class.
        if (dedicatedServer && namesClientClass(itemClass)) {
            return false;
        }
        try {
            return itemClass.getMethod("deriveStackComponents", DataComponentMap.class,
                    DataComponentPatch.Builder.class).getDeclaringClass() == OwoItem.class;
        } catch (NoSuchMethodException | LinkageError e) {
            return false;
        } catch (RuntimeException e) {
            // NeoForge throws this when a server is asked for a client class.
            return false;
        }
    }

    /** Reads class files only, so nothing is loaded. True when a file can't be read. */
    private static boolean namesClientClass(Class<?> type) {
        if (type == null || type == Object.class) {
            return false;
        }
        if (NAMES_CLIENT_CLASS.get(type) || namesClientClass(type.getSuperclass())) {
            return true;
        }
        for (Class<?> parent : type.getInterfaces()) {
            if (namesClientClass(parent)) {
                return true;
            }
        }
        return false;
    }

    private static boolean ownMethodsNameClientClass(Class<?> type) {
        String file = type.getName().substring(type.getName().lastIndexOf('.') + 1) + ".class";
        try (InputStream in = type.getResourceAsStream(file)) {
            if (in == null) {
                return true;
            }
            boolean[] found = new boolean[1];
            new ClassReader(in).accept(new ClassVisitor(Opcodes.ASM9) {
                @Override
                public MethodVisitor visitMethod(int access, String name, String desc, String signature, String[] thrown) {
                    found[0] |= (access & Opcodes.ACC_PUBLIC) != 0
                            && (desc.contains("Lnet/minecraft/client/") || desc.contains("Lcom/mojang/blaze3d/"));
                    return null;
                }
            }, ClassReader.SKIP_CODE | ClassReader.SKIP_DEBUG | ClassReader.SKIP_FRAMES);
            return found[0];
        } catch (IOException | RuntimeException e) {
            return true;
        }
    }
}
