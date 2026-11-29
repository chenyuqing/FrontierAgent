package ai.frontier.mobile;

import java.io.File;
import java.io.IOException;
import java.nio.file.*;
import java.nio.file.attribute.BasicFileAttributes;
import java.util.UUID;

/** Delete only one application's session and its local workspace; links are never followed. */
final class SessionDeletion {
    static void delete(File root, UUID id) throws IOException {
        File base=root.getCanonicalFile();
        File[] paths={new File(base,"workspaces/"+id),new File(base,"sessions/"+id+".json")};
        for(File path:paths) if(!path.getCanonicalFile().equals(path.getAbsoluteFile())) throw new IOException("会话路径无效，未删除");
        for(File file:paths) {
            Path path=file.toPath();
            if(!Files.exists(path,LinkOption.NOFOLLOW_LINKS))continue;
            Files.walkFileTree(path,new SimpleFileVisitor<Path>() {
                @Override public FileVisitResult visitFile(Path entry,BasicFileAttributes attrs)throws IOException {
                    Files.delete(entry);return FileVisitResult.CONTINUE;
                }
                @Override public FileVisitResult postVisitDirectory(Path entry,IOException failure)throws IOException {
                    if(failure!=null)throw failure;Files.delete(entry);return FileVisitResult.CONTINUE;
                }
            });
        }
    }
}
