package br.com.miau.carro;

import android.Manifest;
import android.app.AlarmManager;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.net.Uri;
import android.os.Build;
import android.service.notification.StatusBarNotification;
import org.json.JSONArray;
import org.json.JSONObject;
import java.io.File;
import java.time.*;
import java.time.temporal.ChronoUnit;
import java.util.*;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** SQLite is authoritative. One inexact alarm, reconciled after durable commits. */
public final class CareAlarm extends BroadcastReceiver {
    static final ExecutorService IO = Executors.newSingleThreadExecutor();
    static final String CHECKS = "care_checks", REVIEWS = "care_reviews", KM = "care_odometer", DOCS = "care_documents";
    static final String TAG = "care:";
    static final String ACTION = "br.com.miau.carro.RECONCILE";
    static final String EXTRA = "care_destination";

    @Override public void onReceive(Context context, Intent intent) {
        PendingResult pending = goAsync();
        Context app = context.getApplicationContext();
        IO.execute(() -> {
            try { reconcile(app); } finally { pending.finish(); }
        });
    }
    static NotificationManager manager(Context c) {
        return c.getSystemService(NotificationManager.class);
    }
    static void channels(Context c) {
        if (Build.VERSION.SDK_INT >= 26) {
            NotificationManager m = manager(c);
            m.createNotificationChannel(new NotificationChannel(CHECKS, "Verificações", NotificationManager.IMPORTANCE_DEFAULT));
            m.createNotificationChannel(new NotificationChannel(REVIEWS, "Revisões", NotificationManager.IMPORTANCE_DEFAULT));
            m.createNotificationChannel(new NotificationChannel(KM, "Atualizar quilometragem", NotificationManager.IMPORTANCE_DEFAULT));
            m.createNotificationChannel(new NotificationChannel(DOCS, "Documentos e vencimentos", NotificationManager.IMPORTANCE_DEFAULT));
        }
    }
    static boolean enabled(Context c) {
        return (Build.VERSION.SDK_INT < 33 || c.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED)
            && manager(c).areNotificationsEnabled();
    }
    static boolean channelEnabled(Context c, String channel) {
        return enabled(c) && (Build.VERSION.SDK_INT < 26 ||
            manager(c).getNotificationChannel(channel).getImportance() != NotificationManager.IMPORTANCE_NONE);
    }
    private static PendingIntent alarmIntent(Context c) {
        return PendingIntent.getBroadcast(c, 0, new Intent(c, CareAlarm.class).setAction(ACTION),
            PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
    }
    private static JSONObject read(Context c) throws Exception {
        File f = c.getDatabasePath("miau_carro.db");
        if (!f.exists()) return null;
        try (SQLiteDatabase db = SQLiteDatabase.openDatabase(f.getPath(), null, SQLiteDatabase.OPEN_READONLY);
             Cursor rows = db.rawQuery("SELECT payload FROM garage WHERE id = 1", null)) {
            if (!rows.moveToFirst()) return null;
            JSONObject data = new JSONObject(rows.getString(0));
            int schema = data.getInt("schema");
            if (schema != 1 && schema != 2 && schema != 3 && schema != 4) throw new IllegalStateException("Unsupported schema");
            return data;
        }
    }
    private static String name(JSONObject v) {
        String nick = v.optString("nickname", "").trim();
        return nick.isEmpty() ? v.optString("make") + " " + v.optString("model") : nick;
    }
    static final class Notice {
        final String tag, channel, title, body, vehicle, task;
        final int revision, minute;
        final LocalDate firstDay;
        Notice(String channel, String title, String body, String vehicle, String task, int revision,
               int minute, LocalDate firstDay) {
            this.channel = channel; this.title = title; this.body = body; this.vehicle = vehicle;
            this.task = task; this.revision = revision; this.minute = minute; this.firstDay = firstDay;
            tag = TAG + vehicle + ":" + task;
        }
        String identity(LocalDate day) { return revision + ":" + day; }
        ZonedDateTime at(LocalDate day, ZoneId zone) {
            return day.atTime(minute / 60, minute % 60).atZone(zone);
        }
    }
    private static List<Notice> plan(JSONObject data, LocalDate today, ZoneId zone) throws Exception {
        ArrayList<Notice> result = new ArrayList<>();
        if (data == null) return result;
        Map<String, JSONObject> vehicles = new HashMap<>();
        JSONArray all = data.getJSONArray("vehicles");
        for (int i = 0; i < all.length(); i++) {
            JSONObject v = all.getJSONObject(i);
            String id = v.getString("id");
            vehicles.put(id, v);
            LocalDate first = today;
            if (!v.isNull("odometerAt")) {
                first = Instant.parse(v.getString("odometerAt")).atZone(zone).toLocalDate().plusDays(7);
            }
            result.add(new Notice(KM, "Atualizar quilometragem", name(v) + " · confira o km atual",
                id, "odometer", 0, 480, first));
        }
        JSONArray tasks = data.optJSONArray("careTasks");
        for (int i = 0; tasks != null && i < tasks.length(); i++) {
            JSONObject t = tasks.getJSONObject(i);
            if (t.getBoolean("archived")) continue;
            String vehicle = t.getString("vehicleId");
            JSONObject v = vehicles.get(vehicle);
            if (v == null) throw new IllegalStateException("Missing vehicle");
            int lead = t.optInt("leadDays", 3);
            int minute = t.optInt("reminderMinute", 480);
            if (lead < 0 || lead > 30 || minute < 0 || minute > 1439) throw new IllegalStateException("Bad reminder");
            LocalDate first = t.isNull("dueDay") ? null : LocalDate.parse(t.getString("dueDay")).minusDays(lead);
            boolean kmDue = !t.isNull("dueKm") && !v.isNull("odometer") &&
                (long)t.getInt("dueKm") - v.getInt("odometer") <= 300;
            if (kmDue && (first == null || first.isAfter(today))) first = today;
            if (first == null) continue;
            if (!t.isNull("snoozedUntilDay")) {
                LocalDate snooze = LocalDate.parse(t.getString("snoozedUntilDay"));
                if (snooze.isAfter(first)) first = snooze;
            }
            result.add(new Notice("review".equals(t.optString("category")) ? REVIEWS : CHECKS,
                t.getString("title"), name(v) + " · confira o prazo no Miau Carro",
                vehicle, t.getString("id"), t.getInt("revision"), minute, first));
        }
        JSONArray records = data.optJSONArray("records");
        for (int i = 0; records != null && i < records.length(); i++) {
            JSONObject record = records.getJSONObject(i);
            if (!"document".equals(record.getString("kind")) || record.getBoolean("renewed")) continue;
            String vehicle = record.isNull("vehicleId") ? "" : record.getString("vehicleId");
            JSONObject v = vehicles.get(vehicle);
            if (!vehicle.isEmpty() && v == null) throw new IllegalStateException("Missing vehicle");
            int lead = record.getInt("leadDays"), minute = record.getInt("reminderMinute");
            if (lead < 0 || lead > 90 || minute < 0 || minute > 1439) throw new IllegalStateException("Invalid document");
            LocalDate due = LocalDate.parse(record.getString("day"));
            result.add(new Notice(DOCS, record.getString("title"),
                (v == null ? "Documento pessoal" : name(v)) + " · confira o vencimento",
                vehicle, "doc:" + record.getString("id"), record.getInt("revision"), minute, due.minusDays(lead)));
        }
        return result;
    }
    private static void post(Context c, Notice notice) throws Exception {
        JSONObject payload = new JSONObject();
        payload.put("vehicleId", notice.vehicle);
        payload.put("taskId", notice.task);
        payload.put("revision", notice.revision);
        Intent open = new Intent(c, MainActivity.class)
            .setData(Uri.parse("miaucarro://reminder/" + Uri.encode(notice.tag)))
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP)
            .putExtra(EXTRA, payload.toString());
        PendingIntent tap = PendingIntent.getActivity(c, 0, open,
            PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
        Notification.Builder b = Build.VERSION.SDK_INT >= 26
            ? new Notification.Builder(c, notice.channel) : new Notification.Builder(c);
        b.setSmallIcon(R.drawable.ic_notification).setContentTitle(notice.title)
            .setContentText(notice.body).setContentIntent(tap).setAutoCancel(true)
            .setVisibility(Notification.VISIBILITY_PRIVATE).setOnlyAlertOnce(true);
        String action = "odometer".equals(notice.task) ? "Atualizar km" : notice.task.startsWith("doc:") ? "Ver documento" : "Registrar cuidado";
        b.addAction(new Notification.Action.Builder(R.drawable.ic_notification, action, tap).build());
        manager(c).notify(notice.tag, 1, b.build());
    }
    static void reconcile(Context c) {
        channels(c);
        AlarmManager alarm = c.getSystemService(AlarmManager.class);
        PendingIntent pi = alarmIntent(c);
        try {
            ZonedDateTime now = ZonedDateTime.now();
            LocalDate today = now.toLocalDate();
            ZoneId zone = now.getZone();
            JSONObject snapshot = read(c);
            List<Notice> notices = plan(snapshot, today, zone);
            RecordFiles.sweep(c, snapshot);
            SharedPreferences state = c.getSharedPreferences("care_alarm_v1", Context.MODE_PRIVATE);
            Set<String> keep = new HashSet<>();
            ZonedDateTime next = null;
            for (Notice n : notices) {
                if (!channelEnabled(c, n.channel)) continue;
                String key = n.tag;
                ZonedDateTime when = n.at(n.firstDay.isAfter(today) ? n.firstDay : today, zone);
                String identity = n.identity(today);
                String last = state.getString(key, "");
                if (!n.firstDay.isAfter(today) && !when.isAfter(now)) {
                    keep.add(key);
                    if (!identity.equals(last)) {
                        // Replace stale notice for a previous revision; commit dedup after post.
                        manager(c).cancel(key, 1);
                        post(c, n);
                        state.edit().putString(key, identity).commit();
                    }
                    when = n.at(today.plusDays(1), zone);
                } else if (!n.firstDay.isAfter(today) && identity.equals(last)) {
                    keep.add(key);
                    when = n.at(today.plusDays(1), zone);
                }
                if (next == null || when.isBefore(next)) next = when;
            }
            if (Build.VERSION.SDK_INT >= 23) for (StatusBarNotification old : manager(c).getActiveNotifications()) {
                String tag = old.getTag();
                if (tag != null && tag.startsWith(TAG) && !keep.contains(tag)) manager(c).cancel(tag, old.getId());
            }
            // Retain dedup across dismiss/reopen but drop deleted or archived task keys.
            Set<String> present = new HashSet<>();
            for (Notice n : notices) present.add(n.tag);
            SharedPreferences.Editor editor = state.edit();
            for (String key : state.getAll().keySet()) if (!present.contains(key)) editor.remove(key);
            editor.apply();
            alarm.cancel(pi);
            if (next != null) alarm.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next.toInstant().toEpochMilli(), pi);
        } catch (Exception ignored) {
            // Read/notification failure never modifies the garage. Retry with a bounded delay.
            alarm.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, System.currentTimeMillis() + 30 * 60 * 1000L, pi);
        }
    }
}
