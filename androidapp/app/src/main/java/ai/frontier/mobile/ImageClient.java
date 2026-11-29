package ai.frontier.mobile;

import android.graphics.BitmapFactory;
import android.util.Base64;
import org.json.JSONObject;
import org.json.JSONArray;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.StandardOpenOption;
import java.util.UUID;

/** Images are validated and stored as files; no base64 goes into model history. */
final class ImageClient {
    private final ModelGroup group; private final String key; private final ProviderHttp http=new ProviderHttp();
    ImageClient(ModelGroup group,String key){this.group=group;this.key=key;}
    JSONObject generate(String prompt,Workspace workspace) throws Exception {
        prompt=prompt.trim();if(prompt.isEmpty()||prompt.length()>8000)throw new IOException("生图描述需要 1–8000 字符");
        JSONObject request=new JSONObject().put("model",group.model).put("prompt",prompt).put("n",1);
        if(!group.size.isEmpty())request.put("size",group.size);if(!group.format.isEmpty())request.put("response_format",group.format);
        byte[] response=http.request(Endpoint.resource(group.endpoint,"images/generations"),key,request,24*1024*1024);
        JSONObject json=new JSONObject(new String(response,StandardCharsets.UTF_8));JSONArray rows=json.optJSONArray("data");
        if(rows==null||rows.length()==0)throw new IOException("生图接口没有返回图片");JSONObject item=rows.getJSONObject(0);byte[] bytes;
        if(item.opt("b64_json") instanceof String&&!item.getString("b64_json").isEmpty()){
            try{bytes=Base64.decode(item.getString("b64_json"),Base64.DEFAULT);}catch(IllegalArgumentException e){throw new IOException("图片 Base64 无效");}
        }else if(item.opt("url") instanceof String){
            // Never send the provider credential to the returned CDN URL.
            bytes=http.request(Endpoint.web(item.getString("url")),"",null,16*1024*1024);
        }else throw new IOException("生图接口未返回 Base64 或 HTTPS 图片地址");
        return save(bytes,workspace,prompt);
    }
    static JSONObject save(byte[] bytes,Workspace workspace,String prompt) throws Exception {
        if(bytes.length==0||bytes.length>16*1024*1024)throw new IOException("图片大小不符合要求");
        BitmapFactory.Options o=new BitmapFactory.Options();o.inJustDecodeBounds=true;BitmapFactory.decodeByteArray(bytes,0,bytes.length,o);
        if(o.outWidth<=0||o.outHeight<=0||(long)o.outWidth*o.outHeight>40_000_000)throw new IOException("图片无效或尺寸过大");
        String ext=switch(o.outMimeType==null?"":o.outMimeType){case "image/png"->"png";case "image/jpeg"->"jpg";case "image/webp"->"webp";default->throw new IOException("仅支持 PNG、JPEG 或 WebP 图片");};
        BitmapFactory.Options decode=new BitmapFactory.Options(); decode.inSampleSize=1;
        while(Math.max(o.outWidth,o.outHeight)/decode.inSampleSize>1024)decode.inSampleSize*=2;
        android.graphics.Bitmap decoded=BitmapFactory.decodeByteArray(bytes,0,bytes.length,decode);
        if(decoded==null)throw new IOException("图片无法解码");decoded.recycle();
        String path="outputs/images/"+UUID.randomUUID()+"."+ext;java.io.File file=workspace.resolve(path,true);Files.createDirectories(file.getParentFile().toPath());Files.write(file.toPath(),bytes,StandardOpenOption.CREATE_NEW);
        return new JSONObject().put("path",path).put("prompt",prompt).put("mime",o.outMimeType).put("width",o.outWidth).put("height",o.outHeight).put("message","图片已保存，可预览并分享");
    }
    void cancel(){http.cancel();}
}
