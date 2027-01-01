package br.com.miau.carro;

import android.content.Context;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.security.*;
import java.util.*;
import java.util.concurrent.*;
import javax.crypto.*;
import javax.crypto.spec.*;
import org.json.*;

final class BackupFiles {
    static final int MAX = 24 * 1024 * 1024;
    private static final int ROUNDS = 600000;
    private static final int ENVELOPE_BYTES = 48;
    private static final byte[] MAGIC = new byte[]{'M','C','B','1'};
    private static final ExecutorService IO = Executors.newSingleThreadExecutor();
    private final MainActivity activity;
    BackupFiles(MainActivity activity, BinaryMessenger messenger) {
        this.activity = activity;
        new MethodChannel(messenger, "br.com.miau.carro/backup").setMethodCallHandler((call, result) -> {
            final String password = call.argument("password");
            final String snapshot = call.argument("snapshot");
            final byte[] bytes = call.argument("bytes");
            if (!Arrays.asList("encrypt", "preview", "restoreFiles").contains(call.method)) {
                result.notImplemented(); return;
            }
            IO.execute(() -> {
                try {
                    if (password == null || password.length() < 10 || password.length() > 256)
                        throw new IOException("Password");
                    Object value;
                    if ("encrypt".equals(call.method)) {
                        value = encrypt(pack(activity, snapshot), password);
                    } else {
                        if (bytes == null || bytes.length > MAX + 64) throw new IOException("Size");
                        value = unpack(activity, decrypt(bytes, password), "restoreFiles".equals(call.method));
                    }
                    activity.runOnUiThread(() -> result.success(value));
                } catch (Exception e) {
                    activity.runOnUiThread(() -> result.error("backup", "Não foi possível processar a cópia. Confira a senha, os arquivos e o limite de tamanho.", null));
                }
            });
        });
    }
    private static SecretKey key(String password, byte[] salt) throws Exception {
        PBEKeySpec spec = new PBEKeySpec(password.toCharArray(), salt, ROUNDS, 256);
        try { return new SecretKeySpec(SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).getEncoded(), "AES"); }
        finally { spec.clearPassword(); }
    }
    private static byte[] encrypt(byte[] plain, String password) throws Exception {
        byte[] salt = new byte[16], nonce = new byte[12];
        SecureRandom random = new SecureRandom(); random.nextBytes(salt); random.nextBytes(nonce);
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE, key(password, salt), new GCMParameterSpec(128, nonce));
        cipher.updateAAD(MAGIC);
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        out.write(MAGIC); out.write(salt); out.write(nonce); out.write(cipher.doFinal(plain));
        return out.toByteArray();
    }
    private static byte[] decrypt(byte[] encoded, String password) throws Exception {
        if (encoded.length < 48 || !Arrays.equals(Arrays.copyOfRange(encoded, 0, 4), MAGIC))
            throw new IOException("Format");
        byte[] salt = Arrays.copyOfRange(encoded, 4, 20), nonce = Arrays.copyOfRange(encoded, 20, 32);
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE, key(password, salt), new GCMParameterSpec(128, nonce));
        cipher.updateAAD(MAGIC);
        return cipher.doFinal(encoded, 32, encoded.length - 32);
    }
    private static Map<String,Integer> references(String snapshot) throws Exception {
        JSONObject data = new JSONObject(snapshot);
        if (data.getInt("schema") != 4) throw new IOException("Schema");
        Map<String,Integer> refs = new LinkedHashMap<>();
        JSONArray records = data.getJSONArray("records");
        for (int i = 0; i < records.length(); i++) {
            JSONArray a = records.getJSONObject(i).getJSONArray("attachments");
            for (int j = 0; j < a.length(); j++) {
                JSONObject item = a.getJSONObject(j);
                String id = item.getString("id");
                int length = item.getInt("bytes");
                if (!id.matches("[a-f0-9]{32}\\.(pdf|jpg|png|webp)") || length <= 0 ||
                    length > 10 * 1024 * 1024 || refs.put(id, length) != null) throw new IOException("Reference");
            }
        }
        return refs;
    }
    private static File file(Context c, String id) throws IOException {
        if (!id.matches("[a-f0-9]{32}\\.(pdf|jpg|png|webp)")) throw new IOException("Path");
        File dir = new File(c.getFilesDir(), "records");
        if (!dir.exists() && !dir.mkdirs()) throw new IOException("Directory");
        return new File(dir, id);
    }
    private static byte[] read(File f, int size) throws IOException {
        if (!f.isFile() || f.length() != size) throw new IOException("File size");
        byte[] data = new byte[size];
        try (DataInputStream in = new DataInputStream(new FileInputStream(f))) {
            in.readFully(data);
            if (in.read() != -1) throw new IOException("File changed");
        }
        return data;
    }
    private static byte[] pack(Context c, String snapshot) throws Exception {
        if (snapshot == null) throw new IOException("Snapshot");
        byte[] json = snapshot.getBytes(StandardCharsets.UTF_8);
        Map<String,Integer> refs = references(snapshot);
        // IDs are validated ASCII; writeUTF prefixes their length in two bytes.
        long size = ENVELOPE_BYTES + 8L + json.length;
        for (Map.Entry<String,Integer> ref : refs.entrySet()) size += 2L + ref.getKey().length() + 4L + ref.getValue();
        if (size > MAX || json.length > 4 * 1024 * 1024) throw new IOException("Backup too big");
        ByteArrayOutputStream buf = new ByteArrayOutputStream();
        DataOutputStream out = new DataOutputStream(buf);
        out.writeInt(json.length); out.write(json); out.writeInt(refs.size());
        for (Map.Entry<String,Integer> ref : refs.entrySet()) {
            out.writeUTF(ref.getKey()); out.writeInt(ref.getValue());
            out.write(read(file(c, ref.getKey()), ref.getValue()));
        }
        out.flush();
        return buf.toByteArray();
    }
    private static String unpack(Context c, byte[] plain, boolean restore) throws Exception {
        if (plain.length > MAX) throw new IOException("Size");
        DataInputStream in = new DataInputStream(new ByteArrayInputStream(plain));
        int n = in.readInt();
        if (n < 1 || n > 4 * 1024 * 1024 || n > in.available()) throw new IOException("JSON size");
        byte[] json = new byte[n]; in.readFully(json);
        String snapshot = StandardCharsets.UTF_8.newDecoder().decode(java.nio.ByteBuffer.wrap(json)).toString();
        Map<String,Integer> refs = references(snapshot);
        int count = in.readInt();
        if (count != refs.size()) throw new IOException("Count");
        Map<String,byte[]> files = new LinkedHashMap<>();
        for (int i = 0; i < count; i++) {
            String id = in.readUTF(); int length = in.readInt();
            Integer expected = refs.get(id);
            if (expected == null || expected != length || length > in.available() || files.containsKey(id))
                throw new IOException("Reference");
            byte[] contents = new byte[length]; in.readFully(contents);
            if (!id.endsWith(RecordFiles.extension(contents, Math.min(12, length)))) throw new IOException("Attachment type");
            files.put(id, contents);
        }
        if (in.read() != -1) throw new IOException("Trailing bytes");
        if (restore) {
            // Never overwrite an existing attachment; validate collisions before writing.
            for (Map.Entry<String,byte[]> item : files.entrySet()) {
                File f = file(c, item.getKey());
                if (f.exists() && !Arrays.equals(read(f, item.getValue().length), item.getValue()))
                    throw new IOException("Attachment conflict");
            }
            for (Map.Entry<String,byte[]> item : files.entrySet()) {
                File f = file(c, item.getKey());
                if (f.exists()) {
                    if (!f.setLastModified(System.currentTimeMillis())) throw new IOException("File timestamp");
                    continue;
                }
                File temp = File.createTempFile("restore-", ".tmp", f.getParentFile());
                try {
                    try (FileOutputStream out = new FileOutputStream(temp)) {
                        out.write(item.getValue()); out.getFD().sync();
                    }
                    if (!temp.renameTo(f)) throw new IOException("Write");
                } finally { temp.delete(); }
            }
        }
        return snapshot;
    }
}
