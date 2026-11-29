package ai.frontier.mobile;

import java.nio.file.*;
import java.util.*;

final class DeletionChecks {
    static int run() throws Exception {
        Path root=Files.createTempDirectory("fa-delete-checks");
        try {
            Files.createDirectories(root.resolve("sessions"));Files.createDirectories(root.resolve("workspaces"));
            UUID first=UUID.randomUUID(),other=UUID.randomUUID(),linked=UUID.randomUUID();
            Path work=root.resolve("workspaces/"+first),keep=root.resolve("workspaces/"+other);
            Files.createDirectories(work);Files.createDirectories(keep);
            Files.writeString(root.resolve("sessions/"+first+".json"),"{}");Files.writeString(root.resolve("sessions/"+other+".json"),"{}");
            Files.writeString(work.resolve("report.md"),"delete");Files.writeString(keep.resolve("keep.md"),"keep");
            Files.createSymbolicLink(work.resolve("linked"),keep);
            SessionDeletion.delete(root.toFile(),first);
            check(!Files.exists(root.resolve("sessions/"+first+".json"))&&!Files.exists(work),"session and workspace deleted");
            check(Files.readString(keep.resolve("keep.md")).equals("keep")&&Files.exists(root.resolve("sessions/"+other+".json")),"nested link does not delete other session");
            SessionDeletion.delete(root.toFile(),first);
            check(Files.exists(keep),"repeated deletion preserves other records");
            Files.writeString(root.resolve("sessions/"+linked+".json"),"{}");
            Path link=root.resolve("workspaces/"+linked);Files.createSymbolicLink(link,keep);
            try { SessionDeletion.delete(root.toFile(),linked);throw new AssertionError("root symlink accepted"); } catch(java.io.IOException expected) {}
            check(Files.exists(root.resolve("sessions/"+linked+".json"))&&Files.readString(keep.resolve("keep.md")).equals("keep"),"validate before deleting");
            Files.delete(link);SessionDeletion.delete(root.toFile(),linked);SessionDeletion.delete(root.toFile(),other);
            return 5;
        } finally {
            try(var paths=Files.walk(root)){for(Path path:paths.sorted(Comparator.reverseOrder()).toList())Files.deleteIfExists(path);}
        }
    }
    private static void check(boolean value,String label){if(!value)throw new AssertionError(label);}
}
