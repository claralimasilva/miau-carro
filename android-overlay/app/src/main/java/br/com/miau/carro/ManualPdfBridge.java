package br.com.miau.carro;

import android.content.*;
import android.os.*;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;
import java.io.File;
import java.util.*;

/** One bounded request at a time. No PDF parsing in the Flutter process. */
final class ManualPdfBridge {
    private final MainActivity activity;
    private final Handler handler = new Handler(Looper.getMainLooper());
    private Request active;
    ManualPdfBridge(MainActivity activity, BinaryMessenger messenger) {
        this.activity = activity;
        new MethodChannel(messenger, "br.com.miau.carro/manual").setMethodCallHandler((call, result) -> {
            if ("supported".equals(call.method)) { result.success(Build.VERSION.SDK_INT >= 35); return; }
            if ("cancel".equals(call.method)) {
                if (active != null) active.finish(null, "Busca cancelada.");
                result.success(null); return;
            }
            if (!"search".equals(call.method)) { result.notImplemented(); return; }
            if (Build.VERSION.SDK_INT < 35) { result.error("unsupported", "Pesquisa interna requer Android 15 ou posterior.", null); return; }
            if (active != null) { result.error("busy", "Aguarde a busca atual.", null); return; }
            try {
                String id = call.argument("id"), query = call.argument("query");
                Integer start = call.argument("start");
                if (id == null || !id.endsWith(".pdf") || query == null || query.trim().length() < 2 ||
                    query.length() > 100 || start == null || start < 0) throw new IllegalArgumentException();
                File file = RecordFiles.safeFile(activity, id);
                if (!file.isFile() || file.length() < 5 || file.length() > 10L * 1024 * 1024) throw new IllegalArgumentException();
                Request request = new Request(file, query.trim(), start, result);
                active = request;
                request.begin();
            } catch (Exception e) { result.error("manual", "Manual indisponível ou inválido.", null); }
        });
    }
    private final class Request implements ServiceConnection {
        final File file;
        final String query;
        final int start;
        final MethodChannel.Result result;
        boolean bound, done;
        final Runnable timeout = () -> finish(null, "A leitura demorou demais. Abra o PDF original ou tente outra página.");
        Request(File file, String query, int start, MethodChannel.Result result) {
            this.file=file; this.query=query; this.start=start; this.result=result;
        }
        void begin() {
            try {
                bound = activity.bindService(new Intent(activity, ManualPdfService.class), this, Context.BIND_AUTO_CREATE);
                if (!bound) { finish(null, "Leitor indisponível."); return; }
                handler.postDelayed(timeout, 20000);
            } catch (Exception e) { finish(null, "Leitor indisponível."); }
        }
        @Override public void onServiceConnected(ComponentName name, IBinder binder) {
            if (done) return;
            try (ParcelFileDescriptor fd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)) {
                Bundle data = new Bundle();
                data.putParcelable("fd", fd);
                data.putString("query", query);
                data.putInt("start", start);
                Message message = Message.obtain(null, ManualPdfService.SEARCH);
                message.setData(data);
                message.replyTo = new Messenger(new Handler(Looper.getMainLooper(), response -> {
                    if (done) return true;
                    try {
                        Bundle answer = response.getData();
                        if (answer.containsKey("error")) { finish(null, answer.getString("error")); return true; }
                        ArrayList<Bundle> hits = answer.getParcelableArrayList("hits");
                        List<Map<String,Object>> rows = new ArrayList<>();
                        if (hits != null) for (Bundle item : hits) {
                            Map<String,Object> row = new HashMap<>();
                            row.put("page", item.getInt("page"));
                            row.put("snippet", item.getString("snippet"));
                            rows.add(row);
                        }
                        Map<String,Object> value = new HashMap<>();
                        value.put("hits", rows);
                        value.put("pageCount", answer.getInt("pageCount"));
                        value.put("next", answer.getInt("next"));
                        value.put("textPages", answer.getInt("textPages"));
                        finish(value, null);
                    } catch (Exception e) { finish(null, "Resposta inválida do leitor."); }
                    return true;
                }));
                new Messenger(binder).send(message);
            } catch (Exception e) { finish(null, "Não foi possível abrir o manual."); }
        }
        @Override public void onServiceDisconnected(ComponentName name) { finish(null, "Leitor interrompido."); }
        @Override public void onBindingDied(ComponentName name) { finish(null, "Leitor interrompido."); }
        @Override public void onNullBinding(ComponentName name) { finish(null, "Leitor indisponível."); }
        void finish(Map<String,Object> value, String error) {
            if (done) return;
            done = true;
            handler.removeCallbacks(timeout);
            if (bound) { try { activity.unbindService(this); } catch (Exception ignored) {} }
            if (active == this) active = null;
            if (error == null) result.success(value); else result.error("manual", error, null);
        }
    }
}
