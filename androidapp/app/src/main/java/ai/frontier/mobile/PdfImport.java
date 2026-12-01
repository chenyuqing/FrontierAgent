package ai.frontier.mobile;

import android.content.Context;
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader;
import com.tom_roush.pdfbox.pdmodel.PDDocument;
import com.tom_roush.pdfbox.text.PDFTextStripper;
import java.io.IOException;
import java.nio.charset.StandardCharsets;

final class PdfImport {
    static final int MAX_BYTES = 20 * 1_048_576;
    static byte[] text(Context context, byte[] data, String name) throws Exception {
        if (data.length > MAX_BYTES) throw new IOException("PDF 最多 20 MB，请拆分后导入");
        PDFBoxResourceLoader.init(context.getApplicationContext());
        try (PDDocument document = PDDocument.load(data)) {
            if (document.isEncrypted() || !document.getCurrentAccessPermission().canExtractContent()) throw new IOException("PDF 有密码或不允许提取文字，请导入可读取的副本");
            int count = document.getNumberOfPages(), readable = 0;
            if (count < 1 || count > 200) throw new IOException("PDF 需为 1–200 页，请拆分后导入");
            StringBuilder output = new StringBuilder("来源 PDF：" + name + "\n共 " + count + " 页。以下为文字层提取，图表与扫描内容未识别，请结合原件核对。\n");
            PDFTextStripper stripper = new PDFTextStripper(); stripper.setSortByPosition(true);
            for (int page = 1; page <= count; page++) {
                if (Thread.currentThread().isInterrupted()) throw new InterruptedException("已停止导入");
                stripper.setStartPage(page); stripper.setEndPage(page);
                String value = stripper.getText(document).trim();
                if (!value.isEmpty()) readable++;
                output.append("\n\n--- 第 ").append(page).append(" 页 ---\n").append(value.isEmpty() ? "[本页无可提取文字，可能是扫描页，需要 OCR；不可作为已读取的正文证据。]" : value);
                if (output.toString().getBytes(StandardCharsets.UTF_8).length > Workspace.MAX_FILE_BYTES) throw new IOException("PDF 提取文字超过 1 MB，请拆分后导入");
            }
            if (readable == 0) throw new IOException("这份 PDF 没有文字层，可能是扫描件。请先进行 OCR，再导入研究");
            return output.toString().getBytes(StandardCharsets.UTF_8);
        } catch (com.tom_roush.pdfbox.pdmodel.encryption.InvalidPasswordException error) {
            throw new IOException("PDF 有密码，请导入可读取的副本");
        }
    }
}
