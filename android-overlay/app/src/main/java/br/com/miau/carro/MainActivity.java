package br.com.miau.carro;

import android.Manifest;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.os.Build;
import android.provider.Settings;
import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;
import java.util.HashMap;
import java.util.Map;
import org.json.JSONObject;

public final class MainActivity extends FlutterActivity {
    private MethodChannel reminders;
    private RecordFiles recordFiles;
    private String destination;
    @Override protected void onCreate(android.os.Bundle state) {
        super.onCreate(state);
        readDestination(getIntent());
    }
    private void readDestination(Intent intent) {
        if (intent != null && intent.hasExtra(CareAlarm.EXTRA) && intent.getData() != null && "miaucarro".equals(intent.getData().getScheme())) {
            destination = intent.getStringExtra(CareAlarm.EXTRA);
            intent.removeExtra(CareAlarm.EXTRA);
            if (reminders != null) reminders.invokeMethod("destinationReady", null);
        }
    }
    @Override public void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        readDestination(intent);
    }
    @Override public void configureFlutterEngine(FlutterEngine engine) {
        super.configureFlutterEngine(engine);
        CareAlarm.channels(this);
        reminders = new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), "br.com.miau.carro/reminders");
        reminders.setMethodCallHandler((call, result) -> {
            switch (call.method) {
                case "refresh":
                    CareAlarm.IO.execute(() -> CareAlarm.reconcile(getApplicationContext()));
                    result.success(null); break;
                case "enabled":
                    result.success(CareAlarm.enabled(this)); break;
                case "request":
                    if (Build.VERSION.SDK_INT >= 33 &&
                        checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED &&
                        !getPreferences(MODE_PRIVATE).getBoolean("asked_notifications", false)) {
                        getPreferences(MODE_PRIVATE).edit().putBoolean("asked_notifications", true).apply();
                        requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS}, 42);
                    } else {
                        startActivity(new Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                            .putExtra(Settings.EXTRA_APP_PACKAGE, getPackageName()));
                    }
                    result.success(null); break;
                case "takeDestination":
                    String current = destination; destination = null;
                    try {
                        if (current == null) { result.success(null); break; }
                        JSONObject j = new JSONObject(current);
                        Map<String,Object> m = new HashMap<>();
                        m.put("vehicleId", j.getString("vehicleId"));
                        m.put("taskId", j.getString("taskId"));
                        m.put("revision", j.getInt("revision"));
                        result.success(m);
                    } catch (Exception e) { result.success(null); }
                    break;
                default: result.notImplemented();
            }
        });
        new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), "br.com.miau.carro/preferences")
            .setMethodCallHandler((call, result) -> {
                if ("readTheme".equals(call.method)) {
                    result.success(getSharedPreferences("carro_preferences", MODE_PRIVATE).getString("theme", "system"));
                } else if ("writeTheme".equals(call.method)) {
                    String value = call.arguments();
                    if (!"system".equals(value) && !"light".equals(value) && !"dark".equals(value)) {
                        result.error("invalid", "Tema inválido", null); return;
                    }
                    if (getSharedPreferences("carro_preferences", MODE_PRIVATE).edit().putString("theme", value).commit())
                        result.success(null);
                    else result.error("write", "Falha ao salvar", null);
                } else result.notImplemented();
            });
        new BackupFiles(this, engine.getDartExecutor().getBinaryMessenger());
        new ApkUpdater(this, engine.getDartExecutor().getBinaryMessenger());
        recordFiles = new RecordFiles(this, engine.getDartExecutor().getBinaryMessenger());
    }
    @Override public void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (recordFiles != null) recordFiles.result(requestCode, resultCode, data);
    }
    @Override public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults);
        if (requestCode == 42) CareAlarm.IO.execute(() -> CareAlarm.reconcile(getApplicationContext()));
    }
}
