package br.com.miau.carro;

import android.app.Activity;
import android.content.Intent;
import android.database.Cursor;
import android.net.Uri;
import android.provider.OpenableColumns;
import androidx.core.content.FileProvider;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;
import java.io.*;
import java.util.*;
import java.util.concurrent.*;
import org.json.JSONArray;
import org.json.JSONObject;

/** Explicit SAF selection. No storage permission; copies stay in private app files. */
final class RecordFiles {
    static final int REQUEST = 7041;
    private static final long LIMIT = 10L * 1024 * 1024;
    private static final ExecutorService IO = Executors.newSingleThreadExecutor();
    private final MainActivity activity;
    private MethodChannel.Result pending;
    private boolean pendingPdf;
    private boolean downloading;

    RecordFiles(MainActivity activity, BinaryMessenger messenger) {
        this.activity = activity;
        new MethodChannel(messenger, "br.com.miau.carro/record_files").setMethodCallHandler((call, result) -> {
            if ("pick".equals(call.method) || "pickPdf".equals(call.method)) {
                if (pending != null || downloading) { result.error("busy", "Seleção em andamento.", null); return; }
                try {
                    pendingPdf = "pickPdf".equals(call.method);
                    Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                        .setType(pendingPdf ? "application/pdf" : "*/*");
                    if (!pendingPdf) intent.putExtra(Intent.EXTRA_MIME_TYPES,
                            new String[]{"application/pdf", "image/jpeg", "image/png", "image/webp"});
                    pending = result;
                    activity.startActivityForResult(intent, REQUEST);
                } catch (Exception e) { pending = null; result.error("picker", "Seletor indisponível.", null); }
            } else if ("downloadPdf".equals(call.method)) {
                downloadPdf(call.argument("url"), call.argument("name"), result);
            } else if ("open".equals(call.method)) {
                try {
                    String id = call.argument("id");
                    File file = safeFile(activity, id);
                    if (!file.isFile()) throw new IOException("Missing attachment");
                    Uri uri = FileProvider.getUriForFile(activity, activity.getPackageName() + ".updates", file);
                    Intent view = new Intent(Intent.ACTION_VIEW).setDataAndType(uri, mime(id))
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                    if ("application/pdf".equals(mime(id))) activity.startActivity(view);
                    else activity.startActivity(Intent.createChooser(view, "Abrir anexo"));
                    result.success(null);
                } catch (Exception e) { result.error("open", "Anexo ou visualizador indisponível.", null); }
            } else result.notImplemented();
        });
    }
    // Only direct manufacturer PDF URLs, never search HTML, redirects or user credentials.
    static java.net.URI manualUri(String value) throws Exception {
        if (value == null || value.length() > 2048) throw new IOException("Invalid URL");
        java.net.URI uri = new java.net.URI(value);
        String host = uri.getHost(), path = uri.getPath();
        if (!"https".equals(uri.getScheme()) || uri.getUserInfo() != null || uri.getPort() != -1 ||
                uri.getRawQuery() != null || uri.getRawFragment() != null || host == null || path == null ||
                !uri.equals(uri.normalize()) || path.contains("/../") || path.contains("\\") ||
                !path.toLowerCase(Locale.ROOT).endsWith(".pdf")) throw new IOException("Invalid PDF");
        boolean allowed = ("servicos.fiat.com.br".equals(host) &&
                path.startsWith("/content/dam/fiat/products/handbooks/")) ||
            ("www.vw.com.br".equals(host) &&
                path.startsWith("/idhub/content/dam/onehub_pkw/importers/br/literatura-de-bordo/")) ||
            ("www.honda.com.br".equals(host) &&
                path.startsWith("/pos-venda/motos/sites/customer_service_motos/files/manuais/"));
        if (!allowed) throw new IOException("Unknown manufacturer source");
        return uri;
    }
    private void downloadPdf(String url, String name, MethodChannel.Result callback) {
        if (pending != null || downloading) {
            callback.error("busy", "Outro arquivo está em andamento.", null);
            return;
        }
        downloading = true;
        IO.execute(() -> {
            File destination = null;
            javax.net.ssl.HttpsURLConnection connection = null;
            Map<String, Object> metadata = null;
            try {
                java.net.URI source = manualUri(url);
                long deadline = android.os.SystemClock.elapsedRealtime() + 45000L;
                connection = (javax.net.ssl.HttpsURLConnection) source.toURL().openConnection();
                connection.setConnectTimeout(8000);
                connection.setReadTimeout(8000);
                connection.setInstanceFollowRedirects(false);
                connection.setRequestProperty("Accept", "application/pdf");
                connection.setRequestProperty("Accept-Encoding", "identity");
                if (connection.getResponseCode() != 200) throw new IOException("PDF unavailable");
                int expected = connection.getContentLength();
                if (expected > LIMIT) throw new IOException("File too big");
                String id = UUID.randomUUID().toString().replace("-", "") + ".pdf";
                long total = 0;
                try (BufferedInputStream in = new BufferedInputStream(connection.getInputStream())) {
                    byte[] head = new byte[12];
                    int n = 0;
                    while (n < head.length) {
                        if (android.os.SystemClock.elapsedRealtime() > deadline) throw new IOException("Timeout");
                        int count = in.read(head, n, head.length - n);
                        if (count < 0) break;
                        n += count;
                    }
                    if (!".pdf".equals(extension(head, n))) throw new IOException("PDF required");
                    destination = safeFile(activity, id);
                    total = n;
                    try (FileOutputStream out = new FileOutputStream(destination)) {
                        out.write(head, 0, n);
                        byte[] buffer = new byte[32768];
                        int count;
                        while ((count = in.read(buffer)) != -1) {
                            total += count;
                            if (total > LIMIT || android.os.SystemClock.elapsedRealtime() > deadline)
                                throw new IOException("Download limit");
                            out.write(buffer, 0, count);
                        }
                        if (expected >= 0 && expected != total) throw new IOException("Incomplete PDF");
                        out.getFD().sync();
                    }
                }
                String safeName = name == null ? "Manual.pdf" : name.replaceAll("[\\p{Cntrl}/\\\\]", "_").trim();
                if (safeName.isEmpty()) safeName = "Manual.pdf";
                if (safeName.length() > 120) safeName = safeName.substring(0, 120);
                metadata = new HashMap<>();
                metadata.put("id", id);
                metadata.put("name", safeName);
                metadata.put("mime", "application/pdf");
                metadata.put("bytes", total);
            } catch (Exception ignored) {
                if (destination != null) destination.delete();
            } finally {
                if (connection != null) connection.disconnect();
            }
            final Map<String, Object> result = metadata;
            activity.runOnUiThread(() -> {
                downloading = false;
                if (result == null) callback.error("download", "PDF indisponível ou maior que 10 MiB.", null);
                else callback.success(result);
            });
        });
    }
    private static File directory(android.content.Context c) {
        return new File(c.getFilesDir(), "records");
    }
    static File safeFile(android.content.Context c, String id) throws IOException {
        if (id == null || !id.matches("[a-f0-9]{32}\\.(pdf|jpg|png|webp)")) throw new IOException("Invalid id");
        File dir = directory(c);
        if (!dir.exists() && !dir.mkdirs()) throw new IOException("Directory");
        return new File(dir, id);
    }
    private static String mime(String id) {
        if (id.endsWith(".pdf")) return "application/pdf";
        if (id.endsWith(".jpg")) return "image/jpeg";
        if (id.endsWith(".png")) return "image/png";
        return "image/webp";
    }
    static String extension(byte[] head, int n) throws IOException {
        if (n >= 5 && head[0] == '%' && head[1] == 'P' && head[2] == 'D' && head[3] == 'F' && head[4] == '-') return ".pdf";
        if (n >= 3 && (head[0] & 255) == 255 && (head[1] & 255) == 216 && (head[2] & 255) == 255) return ".jpg";
        if (n >= 8 && (head[0] & 255) == 137 && head[1] == 'P' && head[2] == 'N' && head[3] == 'G' &&
            head[4] == 13 && head[5] == 10 && head[6] == 26 && head[7] == 10) return ".png";
        if (n >= 12 && head[0] == 'R' && head[1] == 'I' && head[2] == 'F' && head[3] == 'F' &&
            head[8] == 'W' && head[9] == 'E' && head[10] == 'B' && head[11] == 'P') return ".webp";
        throw new IOException("Unsupported file");
    }
    boolean result(int request, int status, Intent data) {
        if (request != REQUEST) return false;
        final MethodChannel.Result callback = pending;
        final boolean pdfOnly = pendingPdf;
        pending = null;
        if (callback == null) return true;
        if (status != Activity.RESULT_OK || data == null || data.getData() == null) {
            callback.success(null); return true;
        }
        final Uri uri = data.getData();
        IO.execute(() -> {
            File destination = null;
            try {
                if (!"content".equals(uri.getScheme())) throw new IOException("Invalid URI");
                String name = "Anexo";
                try (Cursor cursor = activity.getContentResolver().query(uri,
                    new String[]{OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE}, null, null, null)) {
                    if (cursor != null && cursor.moveToFirst()) {
                        if (!cursor.isNull(0)) name = cursor.getString(0);
                        if (!cursor.isNull(1) && cursor.getLong(1) > LIMIT) throw new IOException("File too big");
                    }
                }
                name = name.replaceAll("[\\p{Cntrl}/\\\\]", "_").trim();
                if (name.isEmpty()) name = "Anexo";
                if (name.length() > 120) name = name.substring(0, 120);
                String id;
                long total;
                try (InputStream raw = activity.getContentResolver().openInputStream(uri)) {
                    if (raw == null) throw new IOException("No input");
                    BufferedInputStream in = new BufferedInputStream(raw);
                    byte[] head = new byte[12];
                    int n = 0;
                    while (n < head.length) {
                        int count = in.read(head, n, head.length - n);
                        if (count < 0) break;
                        if (count == 0) continue;
                        n += count;
                    }
                    String ext = extension(head, n);
                    if (pdfOnly && !".pdf".equals(ext)) throw new IOException("PDF required");
                    id = UUID.randomUUID().toString().replace("-", "") + ext;
                    destination = safeFile(activity, id);
                    total = n;
                    try (FileOutputStream out = new FileOutputStream(destination)) {
                        out.write(head, 0, n);
                        byte[] buffer = new byte[32768]; int count;
                        while ((count = in.read(buffer)) != -1) {
                            total += count;
                            if (total > LIMIT) throw new IOException("File too big");
                            out.write(buffer, 0, count);
                        }
                        out.getFD().sync();
                    }
                }
                Map<String, Object> metadata = new HashMap<>();
                metadata.put("id", id); metadata.put("name", name); metadata.put("mime", mime(id)); metadata.put("bytes", total);
                activity.runOnUiThread(() -> callback.success(metadata));
            } catch (Exception e) {
                if (destination != null) destination.delete();
                activity.runOnUiThread(() -> callback.error("import", pdfOnly ? "Selecione um PDF de até 10 MiB." : "Não foi possível copiar. Use PDF, JPG, PNG ou WebP de até 10 MiB.", null));
            }
        });
        return true;
    }
    /** Only sweep after a validated schema-4 read. A grace period protects an in-progress form. */
    static void sweep(android.content.Context c, JSONObject snapshot) {
        if (snapshot == null || snapshot.optInt("schema") != 4) return;
        try {
            Set<String> keep = new HashSet<>();
            JSONArray records = snapshot.getJSONArray("records");
            for (int i = 0; i < records.length(); i++) {
                JSONArray files = records.getJSONObject(i).getJSONArray("attachments");
                for (int j = 0; j < files.length(); j++) keep.add(files.getJSONObject(j).getString("id"));
            }
            File[] files = directory(c).listFiles();
            if (files == null) return;
            long threshold = System.currentTimeMillis() - 7L * 24 * 60 * 60 * 1000;
            for (File f : files) {
                if (f.isFile() && f.getName().matches("[a-f0-9]{32}\\.(pdf|jpg|png|webp)") &&
                    !keep.contains(f.getName()) && f.lastModified() < threshold) f.delete();
            }
        } catch (Exception ignored) { /* never delete on a malformed read */ }
    }
}
