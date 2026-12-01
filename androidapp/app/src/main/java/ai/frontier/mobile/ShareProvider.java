package ai.frontier.mobile;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import android.provider.OpenableColumns;
import java.io.File;
import java.io.FileNotFoundException;

/** Read-only temporary exports, accessible only with an explicit URI grant. */
public final class ShareProvider extends ContentProvider {
    @Override public boolean onCreate(){return true;}
    private File file(Uri uri) throws FileNotFoundException {
        try {
            if(uri.getPathSegments().size()!=2)throw new Exception();
            java.util.UUID.fromString(uri.getPathSegments().get(0));
            File root=new File(getContext().getCacheDir(),"shared").getCanonicalFile();
            File file=new File(root,uri.getPathSegments().get(0)+"/"+uri.getPathSegments().get(1)).getCanonicalFile();
            if(!file.toPath().startsWith(root.toPath())||!file.isFile())throw new Exception();return file;
        }catch(Exception e){throw new FileNotFoundException("分享文件不可用");}
    }
    @Override public ParcelFileDescriptor openFile(Uri uri,String mode) throws FileNotFoundException {
        if(!"r".equals(mode))throw new FileNotFoundException("仅可读取");return ParcelFileDescriptor.open(file(uri),ParcelFileDescriptor.MODE_READ_ONLY);
    }
    @Override public String getType(Uri uri){String p=uri.getLastPathSegment();return p!=null&&p.endsWith(".pdf")?"application/pdf":p!=null&&p.endsWith(".png")?"image/png":p!=null&&p.endsWith(".jpg")?"image/jpeg":p!=null&&p.endsWith(".webp")?"image/webp":"text/plain";}
    @Override public Cursor query(Uri uri,String[] projection,String selection,String[] args,String sort){
        try{File f=file(uri);String[] columns=projection==null?new String[]{OpenableColumns.DISPLAY_NAME,OpenableColumns.SIZE}:projection;MatrixCursor c=new MatrixCursor(columns);Object[] values=new Object[columns.length];for(int i=0;i<columns.length;i++)values[i]=columns[i].equals(OpenableColumns.DISPLAY_NAME)?f.getName():columns[i].equals(OpenableColumns.SIZE)?f.length():null;c.addRow(values);return c;}catch(Exception e){return null;}
    }
    @Override public Uri insert(Uri uri,ContentValues values){throw new UnsupportedOperationException();}
    @Override public int update(Uri uri,ContentValues values,String selection,String[] args){throw new UnsupportedOperationException();}
    @Override public int delete(Uri uri,String selection,String[] args){throw new UnsupportedOperationException();}
}
