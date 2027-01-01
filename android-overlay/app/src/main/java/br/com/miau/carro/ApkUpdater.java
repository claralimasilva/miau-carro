package br.com.miau.carro;

import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.net.Uri;
import android.os.Build;
import android.provider.Settings;
import androidx.core.content.FileProvider;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;
import org.json.JSONObject;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.*;
import java.util.concurrent.*;

final class ApkUpdater {
    private static final String FEED = "https://raw.githubusercontent.com/claralimasilva/miau-carro/release-feed/version.json";
    private static final String APK_BASE = "https://github.com/claralimasilva/miau-carro/releases/download/";
    private static final long MAX_APK = 300L * 1024 * 1024;
    private static final ExecutorService IO = Executors.newSingleThreadExecutor();
    private final MainActivity activity;
    private final MethodChannel channel;
    private boolean busy = false;

    ApkUpdater(MainActivity activity, BinaryMessenger messenger) {
        this.activity = activity;
        channel = new MethodChannel(messenger, "br.com.miau.carro/update");
        channel.setMethodCallHandler((call, result) -> {
            if ("installed".equals(call.method)) {
                try {
                    PackageInfo p = installed();
                    Map<String,Object> values = new HashMap<>();
                    values.put("version", p.versionName); values.put("versionCode", code(p));
                    result.success(values);
                } catch (Exception e) { result.error("installed", "Versão indisponível", null); }
                return;
            }
            if (busy) { result.error("busy", "Operação em andamento", null); return; }
            if ("check".equals(call.method)) {
                final boolean manual = Boolean.TRUE.equals(call.argument("manual"));
                busy = true;
                IO.execute(() -> {
                    try {
                        android.content.SharedPreferences cache=activity.getSharedPreferences("carro_update_cache",0);
                        long installedCode=code(installed()), now=System.currentTimeMillis();
                        long stamp=cache.getLong("checked",0), elapsed=now-stamp;
                        boolean valid=!manual && cache.getLong("installed",-1)==installedCode && elapsed>=0 && elapsed<6*60*60*1000L;
                        String version=valid?cache.getString("version",null):null;
                        long releaseCode=valid?cache.getLong("code",-1):-1;
                        if (version==null || !version.matches("[0-9]+\\.[0-9]+\\.[0-9]+") || releaseCode<1 || releaseCode>2100000000L) {
                            Release release=manifest();
                            version=release.version; releaseCode=release.code; stamp=System.currentTimeMillis();
                            cache.edit().putLong("installed",installedCode).putLong("checked",stamp)
                                .putString("version",version).putLong("code",releaseCode).apply();
                        }
                        Map<String,Object> info = new HashMap<>();
                        info.put("version", version);
                        info.put("versionCode", releaseCode);
                        info.put("available", releaseCode > installedCode);
                        info.put("checkedAt",stamp);
                        finish(result, info, null);
                    } catch (Exception e) { finish(result, null, "Não foi possível consultar a versão."); }
                });
            } else if ("install".equals(call.method)) {
                if (!activity.getPackageManager().canRequestPackageInstalls()) {
                    activity.startActivity(new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:" + activity.getPackageName())));
                    result.success("permission");
                    return;
                }
                busy = true;
                final Number expected = call.argument("versionCode");
                IO.execute(() -> {
                    File candidate = null;
                    try {
                        Release release = manifest();
                        if (expected == null || release.code != expected.longValue() || release.code <= code(installed()))
                            throw new IOException("Manifest changed");
                        File dir = new File(activity.getCacheDir(), "updates");
                        if (!dir.exists() && !dir.mkdirs()) throw new IOException("Cache");
                        // Delete old files from our own update cache, not app data.
                        File[] old = dir.listFiles();
                        if (old != null) for (File file : old) if (file.isFile()) file.delete();
                        candidate = new File(dir, "miau-carro.apk");
                        download(release, candidate);
                        verify(release, candidate);
                        final File verified = candidate;
                        activity.runOnUiThread(() -> {
                            try {
                                if (activity.isFinishing() || activity.isDestroyed()) throw new IOException("Activity closed");
                                Uri uri = FileProvider.getUriForFile(activity, activity.getPackageName() + ".updates", verified);
                                Intent intent = new Intent(Intent.ACTION_VIEW).setDataAndType(uri, "application/vnd.android.package-archive")
                                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                                activity.startActivity(intent);
                                result.success("installer");
                            } catch (Exception e) { verified.delete(); result.error("install", "Não foi possível abrir o instalador.", null); }
                            finally { busy = false; }
                        });
                    } catch (Exception e) {
                        if (candidate != null) candidate.delete();
                        finish(result, null, "Não foi possível baixar ou verificar o APK. Nenhuma instalação foi iniciada.");
                    }
                });
            } else result.notImplemented();
        });
    }
    private void finish(MethodChannel.Result r, Object value, String error) {
        activity.runOnUiThread(() -> {
            busy = false;
            if (error == null) r.success(value);
            else r.error("update", error, null);
        });
    }
    private PackageInfo installed() throws Exception {
        return activity.getPackageManager().getPackageInfo(activity.getPackageName(), signatureFlags());
    }
    private static int signatureFlags() {
        return Build.VERSION.SDK_INT >= 28 ? PackageManager.GET_SIGNING_CERTIFICATES : PackageManager.GET_SIGNATURES;
    }
    private static long code(PackageInfo p) {
        return Build.VERSION.SDK_INT >= 28 ? p.getLongVersionCode() : p.versionCode;
    }
    private static Set<String> signatures(PackageInfo p) throws Exception {
        Signature[] values = Build.VERSION.SDK_INT >= 28 && p.signingInfo != null
            ? p.signingInfo.getApkContentsSigners() : p.signatures;
        if (values == null || values.length == 0) throw new IOException("No certificates");
        Set<String> result = new HashSet<>();
        for (Signature s : values) result.add(hex(MessageDigest.getInstance("SHA-256").digest(s.toByteArray())));
        return result;
    }
    private static String hex(byte[] data) {
        StringBuilder b = new StringBuilder();
        for (byte v : data) b.append(String.format(Locale.ROOT, "%02x", v & 255));
        return b.toString();
    }
    private static final class Release {
        final String version, hash, cert;
        final long code;
        Release(JSONObject j) throws Exception {
            if (j.getInt("schema") != 1 || !"miau-carro".equals(j.getString("app")) ||
                !"br.com.miau.carro".equals(j.getString("packageName"))) throw new IOException("Wrong app");
            version = j.getString("version"); code = j.getLong("versionCode");
            hash = j.getString("sha256"); cert = j.getString("signingCertificateSha256");
            if (!version.matches("[0-9]+\\.[0-9]+\\.[0-9]+") || code < 1 || code > 2100000000L ||
                !hash.matches("[a-f0-9]{64}") || !cert.matches("[a-f0-9]{64}") ||
                !j.getString("apkUrl").equals(url())) throw new IOException("Invalid version");
        }
        String url() { return APK_BASE + "v" + version + "/miau-carro.apk"; }
    }
    private static HttpURLConnection connect(String url) throws Exception {
        HttpURLConnection c = (HttpURLConnection)new URL(url).openConnection();
        c.setInstanceFollowRedirects(false); c.setConnectTimeout(8000); c.setReadTimeout(12000);
        c.setRequestProperty("Cache-Control", "no-cache"); c.setUseCaches(false);
        return c;
    }
    private Release manifest() throws Exception {
        HttpURLConnection c = connect(FEED);
        try {
            if (c.getResponseCode() != 200) throw new IOException("Feed");
            try (InputStream in = c.getInputStream(); ByteArrayOutputStream out = new ByteArrayOutputStream()) {
                byte[] buffer = new byte[2048]; int n;
                long start = System.nanoTime();
                while ((n = in.read(buffer)) != -1) {
                    if (out.size() + n > 16384 || System.nanoTime() - start > 20_000_000_000L)
                        throw new IOException("Feed size/time");
                    out.write(buffer, 0, n);
                }
                Release release = new Release(new JSONObject(out.toString(StandardCharsets.UTF_8.name())));
                if (!signatures(installed()).contains(release.cert)) throw new IOException("Certificate mismatch");
                return release;
            }
        } finally { c.disconnect(); }
    }
    private static boolean allowed(URL u) {
        return "https".equals(u.getProtocol()) && u.getUserInfo() == null &&
            (u.getPort() == -1 || u.getPort() == 443) &&
            ("github.com".equals(u.getHost()) || "release-assets.githubusercontent.com".equals(u.getHost()) ||
             "objects.githubusercontent.com".equals(u.getHost()));
    }
    private void download(Release r, File file) throws Exception {
        URL url = new URL(r.url());
        for (int redirects = 0; redirects <= 4; redirects++) {
            if (!allowed(url)) throw new IOException("Unexpected host");
            HttpURLConnection c = connect(url.toString());
            try {
                int status = c.getResponseCode();
                if (status >= 300 && status < 400) {
                    String location = c.getHeaderField("Location");
                    if (location == null) throw new IOException("Redirect");
                    url = new URL(url, location);
                    continue;
                }
                long length = c.getContentLengthLong();
                if (status != 200 || length > MAX_APK) throw new IOException("Download");
                long size = 0, start = System.nanoTime();
                MessageDigest digest = MessageDigest.getInstance("SHA-256");
                try (InputStream in = c.getInputStream(); FileOutputStream out = new FileOutputStream(file)) {
                    byte[] bytes = new byte[65536]; int n; int last = -1;
                    while ((n = in.read(bytes)) != -1) {
                        size += n;
                        if (size > MAX_APK || System.nanoTime() - start > 300_000_000_000L)
                            throw new IOException("Download limit");
                        digest.update(bytes, 0, n); out.write(bytes, 0, n);
                        int percent = length > 0 ? (int)(size * 100 / length) : -1;
                        if (percent != last) {
                            last = percent;
                            final int value = percent;
                            activity.runOnUiThread(() -> channel.invokeMethod("progress", value));
                        }
                    }
                    out.getFD().sync();
                }
                if (size == 0 || (length >= 0 && length != size) || !r.hash.equals(hex(digest.digest())))
                    throw new IOException("APK hash");
                return;
            } finally { c.disconnect(); }
        }
        throw new IOException("Too many redirects");
    }
    private void verify(Release r, File file) throws Exception {
        PackageInfo installed = installed();
        PackageInfo apk = activity.getPackageManager().getPackageArchiveInfo(file.getPath(), signatureFlags());
        if (apk == null || !installed.packageName.equals(apk.packageName) ||
            !r.version.equals(apk.versionName) || code(apk) != r.code || code(apk) <= code(installed) ||
            !signatures(installed).equals(signatures(apk)) || !signatures(apk).contains(r.cert)) {
            throw new IOException("APK identity");
        }
    }
}
