package br.com.miau.carro;

import android.app.Service;
import android.content.Intent;
import android.graphics.pdf.PdfRenderer;
import android.graphics.pdf.content.PdfPageTextContent;
import android.os.*;
import java.text.Normalizer;
import java.util.ArrayList;
import java.util.Locale;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** Untrusted PDFs are parsed in an isolated process, with only a read-only fd. */
public final class ManualPdfService extends Service {
    static final int SEARCH = 1;
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final Messenger endpoint = new Messenger(new Handler(Looper.getMainLooper(), message -> {
        if (message.what != SEARCH || message.replyTo == null) return false;
        Bundle request = message.getData();
        Messenger reply = message.replyTo;
        worker.execute(() -> {
            Bundle answer;
            try {
                if (Build.VERSION.SDK_INT < 35) throw new IllegalStateException("unsupported");
                answer = Search35.scan(request);
            } catch (Exception e) {
                answer = new Bundle();
                answer.putString("error", "Não foi possível ler o texto deste PDF. Ele pode estar protegido, incompleto ou sem suporte.");
            }
            Message response = Message.obtain(null, SEARCH);
            response.setData(answer);
            try { reply.send(response); } catch (RemoteException ignored) {}
        });
        return true;
    }));
    @Override public IBinder onBind(Intent intent) { return endpoint.getBinder(); }
    @Override public void onDestroy() { worker.shutdownNow(); super.onDestroy(); }

    @android.annotation.TargetApi(35)
    private static final class Search35 {
        static Bundle scan(Bundle request) throws Exception {
            ParcelFileDescriptor fd = request.getParcelable("fd", ParcelFileDescriptor.class);
            if (fd == null) throw new IllegalArgumentException();
            String query = request.getString("query", "").trim();
            int start = request.getInt("start", 0);
            if (query.length() < 2 || query.length() > 100 || start < 0) {
                fd.close(); throw new IllegalArgumentException();
            }
            ArrayList<Bundle> hits = new ArrayList<>();
            int count, end, scannedText = 0;
            // Renderer owns fd on success; close it on construction failure.
            PdfRenderer renderer;
            try { renderer = new PdfRenderer(fd); }
            catch (Exception e) { fd.close(); throw e; }
            try (PdfRenderer pdf = renderer) {
                count = pdf.getPageCount();
                if (start > count) throw new IllegalArgumentException();
                end = Math.min(count, start + 16);
                String needle = fold(query);
                for (int i = start; i < end; i++) {
                    try (PdfRenderer.Page page = pdf.openPage(i)) {
                        StringBuilder text = new StringBuilder();
                        for (PdfPageTextContent item : page.getTextContents()) {
                            String part = item.getText();
                            if (part == null) continue;
                            int remaining = 100000 - text.length();
                            if (remaining <= 0) break;
                            text.append(part, 0, Math.min(part.length(), remaining)).append(' ');
                        }
                        String plain = text.toString().replaceAll("\\s+", " ").trim();
                        if (!plain.isEmpty()) scannedText++;
                        // Find the query accent-insensitively without inventing text.
                        String normalized = fold(plain);
                        int at = normalized.indexOf(needle);
                        if (at < 0) continue;
                        // Keep original characters, even if normalization changed offsets.
                        int from = Math.max(0, Math.min(plain.length(), at) - 70);
                        int to = Math.min(plain.length(), Math.max(from, at) + query.length() + 180);
                        Bundle hit = new Bundle();
                        hit.putInt("page", i + 1);
                        hit.putString("snippet", (from > 0 ? "…" : "") + plain.substring(from, to) + (to < plain.length() ? "…" : ""));
                        hits.add(hit);
                    }
                }
            }
            Bundle answer = new Bundle();
            answer.putParcelableArrayList("hits", hits);
            answer.putInt("pageCount", count);
            answer.putInt("next", end);
            answer.putInt("textPages", scannedText);
            return answer;
        }
        private static String fold(String value) {
            return Normalizer.normalize(value, Normalizer.Form.NFD).replaceAll("\\p{M}+", "").toLowerCase(Locale.ROOT);
        }
    }
}
