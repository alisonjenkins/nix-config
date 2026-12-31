package magicvrmemory.patch;

import java.util.List;
import java.util.Set;
import net.neoforged.fml.ModList;
import net.neoforged.neoforgespi.language.ModFileScanData;
import net.neoforged.neoforgespi.language.ModFileScanData.ClassData;
import org.apache.logging.log4j.LogManager;
import org.apache.logging.log4j.Logger;

/**
 * Clears ModFileScanData.getClasses() after load. Annotations are never touched.
 * Runs once, at title screen.
 */
public final class ScanDataPatch {
    private static final Logger LOG = LogManager.getLogger("magicvrmemory");

    private ScanDataPatch() {
    }

    public static void run() {
        ModList modList = ModList.get();
        if (modList == null) {
            LOG.warn("scanData: ModList is not available, nothing cleared");
            return;
        }
        List<ModFileScanData> scans = modList.getAllScanData();
        long count = 0;
        for (ModFileScanData scan : scans) {
            Set<ClassData> classes = scan.getClasses();
            count += classes.size();
            classes.clear();
        }
        LOG.info("scanData: cleared {} class entries from {} mod scan results (annotations kept)", count, scans.size());
    }
}
