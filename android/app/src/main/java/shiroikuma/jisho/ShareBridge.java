package shiroikuma.jisho;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.ClipData;
import android.content.ComponentName;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.ImageDecoder;
import android.graphics.Rect;
import android.media.ThumbnailUtils;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.text.TextUtils;

import androidx.annotation.NonNull;
import androidx.core.content.FileProvider;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.text.Collator;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/**
 * The system's half of the share dialog: who takes what is shared, their
 * names and icons, the destinations inside another app, and the hand-over.
 * Order, hidden apps, direct targets and edits are kept by Dart.
 *
 * The contract between the 白い熊 apps: an app that answers {@link #ACTION_PICK}
 * lets one of its destinations be chosen and gives back an opaque text, which
 * goes with every later {@link #ACTION_SEND_TO}.
 *
 * Channel: {@code shiroikuma.jisho/share}.
 */
public final class ShareBridge {
    static final int PICK_REQUEST = 0x5D01;

    private static final String ACTION_PICK = "shiroikuma.action.PICK_SHARE_DESTINATION";
    private static final String ACTION_SEND_TO = "shiroikuma.action.SEND_TO_DESTINATION";
    private static final String EXTRA_DESTINATION = "shiroikuma.extra.SHARE_DESTINATION";
    private static final String EXTRA_LABEL = "shiroikuma.extra.SHARE_DESTINATION_LABEL";
    private static final String EXTRA_ICON = "shiroikuma.extra.SHARE_DESTINATION_ICON";
    private static final String EXTRA_PROTECTED = "shiroikuma.extra.SHARE_DESTINATION_PROTECTED";
    /** The mark of a window that takes a text as it is; the type of its filter does not tell. */
    private static final String TAKES_TEXT = "shiroikuma.share.TEXT";

    private static final int EDGE = 96;
    private static final int MOST_BYTES = 128 * 1024;
    private static final long DAY = 24 * 3600 * 1000L;

    private final Activity activity;
    private final ExecutorService worker = Executors.newFixedThreadPool(2);
    private final Handler main = new Handler(Looper.getMainLooper());
    private MethodChannel.Result picking;

    ShareBridge(Activity activity) {
        this.activity = activity;
    }

    private interface Work {
        Object run() throws Exception;
    }

    /** Off the main thread: names and icons are read out of many packages. */
    private void answer(MethodChannel.Result result, Work work) {
        worker.execute(() -> {
            Object made = null;
            try {
                made = work.run();
            } catch (Exception | OutOfMemoryError e) {
                // Null tells Dart that there is nothing.
            }
            final Object out = made;
            main.post(() -> result.success(out));
        });
    }

    void register(@NonNull FlutterEngine engine) {
        new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), "shiroikuma.jisho/share")
            .setMethodCallHandler((call, result) -> {
                switch (call.method) {
                    case "targets":
                        answer(result, () -> targets(intent(call), size(call)));
                        break;
                    case "offering":
                        answer(result, this::offering);
                        break;
                    case "label":
                        answer(result, () -> pm().getActivityInfo(
                            ComponentName.unflattenFromString(call.argument("key")), 0).loadLabel(pm()).toString());
                        break;
                    case "apps":
                        answer(result, this::apps);
                        break;
                    case "appIcon":
                        answer(result, () -> FilesBridge.png(FilesBridge.draw(
                            pm().getApplicationIcon((String) call.argument("app")), size(call))));
                        break;
                    case "picture":
                        answer(result, () -> FilesBridge.png(square(new File((String) call.argument("path")))));
                        break;
                    case "pick":
                        pick(call.argument("app"), call.argument("destination"), result);
                        break;
                    case "send":
                        result.success(send(call));
                        break;
                    default:
                        result.notImplemented();
                }
            });
    }

    private PackageManager pm() {
        return activity.getPackageManager();
    }

    private static int size(MethodCall call) {
        final Integer size = call.argument("size");
        return size == null ? EDGE : Math.max(1, Math.min(size, 512));
    }

    private Uri uriOf(File file) {
        return FileProvider.getUriForFile(activity, BuildConfig.APPLICATION_ID + ".provider", file);
    }

    private Intent intent(MethodCall call) {
        final String text = call.argument("text");
        final String subject = call.argument("subject");
        final String path = call.argument("path");
        final String mime = call.argument("mime");
        final Intent send = new Intent(Intent.ACTION_SEND).setType(mime == null ? "text/plain" : mime);
        if (text != null) send.putExtra(Intent.EXTRA_TEXT, text);
        if (subject != null) send.putExtra(Intent.EXTRA_SUBJECT, subject);
        if (path != null) {
            final Uri uri = uriOf(new File(path));
            send.putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            send.setClipData(ClipData.newRawUri("", uri));
        }
        return send;
    }

    private boolean isOther(ActivityInfo info) {
        return info.exported && !info.packageName.equals(activity.getPackageName());
    }

    private List<Map<String, Object>> targets(Intent send, int size) {
        final Map<String, Map<String, Object>> found = new LinkedHashMap<>();
        for (ResolveInfo info : pm().queryIntentActivities(send, PackageManager.MATCH_DEFAULT_ONLY)) {
            if (!isOther(info.activityInfo)) continue;
            final String key = new ComponentName(info.activityInfo.packageName, info.activityInfo.name)
                .flattenToString();
            if (found.containsKey(key)) continue;
            final Map<String, Object> one = new HashMap<>();
            one.put("key", key);
            one.put("label", info.loadLabel(pm()).toString());
            try {
                one.put("icon", FilesBridge.png(FilesBridge.draw(info.loadIcon(pm()), size)));
            } catch (RuntimeException e) {
                // A pill without its icon shows the sign of sharing.
            }
            found.put(key, one);
        }
        return byName(new ArrayList<>(found.values()), "label");
    }

    private static List<Map<String, Object>> byName(List<Map<String, Object>> all, String key) {
        final Collator names = Collator.getInstance();
        all.sort((a, b) -> names.compare((String) a.get(key), (String) b.get(key)));
        return all;
    }

    /** The apps that have places of their own to offer. */
    private List<Map<String, Object>> offering() {
        final Map<String, Map<String, Object>> found = new LinkedHashMap<>();
        for (ResolveInfo info : pm().queryIntentActivities(new Intent(ACTION_PICK), PackageManager.MATCH_DEFAULT_ONLY)) {
            if (!isOther(info.activityInfo)) continue;
            final Map<String, Object> one = new HashMap<>();
            one.put("app", info.activityInfo.packageName);
            one.put("label", info.activityInfo.applicationInfo.loadLabel(pm()).toString());
            found.put(info.activityInfo.packageName, one);
        }
        return new ArrayList<>(found.values());
    }

    private List<Map<String, Object>> apps() {
        final List<Map<String, Object>> out = new ArrayList<>();
        for (ApplicationInfo info : pm().getInstalledApplications(0)) {
            if (info.icon == 0) continue;
            final Map<String, Object> one = new HashMap<>();
            one.put("id", info.packageName);
            one.put("name", info.loadLabel(pm()).toString());
            out.add(one);
        }
        return byName(out, "name");
    }

    // ------------------------------------------------------------ a destination in another app

    private void pick(String app, String destination, MethodChannel.Result result) {
        if (picking != null) picking.success(null);
        picking = null;
        final Intent ask = new Intent(ACTION_PICK).setPackage(app);
        if (destination != null) ask.putExtra(EXTRA_DESTINATION, destination);
        try {
            activity.startActivityForResult(ask, PICK_REQUEST);
            picking = result;
        } catch (ActivityNotFoundException | SecurityException e) {
            result.error("gone", null, null);
        }
    }

    /** True when the answer was ours. */
    boolean onActivityResult(int request, int code, Intent data) {
        if (request != PICK_REQUEST) return false;
        final MethodChannel.Result result = picking;
        picking = null;
        if (result == null) return true;
        final String to = code == Activity.RESULT_OK && data != null ? data.getStringExtra(EXTRA_DESTINATION) : null;
        if (to == null || to.isEmpty()) {
            result.success(null);
            return true;
        }
        final Map<String, Object> picked = new HashMap<>();
        picked.put("destination", to);
        picked.put("label", data.getStringExtra(EXTRA_LABEL));
        picked.put("picture", checked(data.getByteArrayExtra(EXTRA_ICON)));
        picked.put("protected", data.getBooleanExtra(EXTRA_PROTECTED, false));
        result.success(picked);
        return true;
    }

    /** It comes from another app: its size is looked at before it is decoded, and what is kept is encoded anew. */
    private static byte[] checked(byte[] bytes) {
        try {
            if (bytes == null || bytes.length == 0 || bytes.length > MOST_BYTES) return null;
            final BitmapFactory.Options size = new BitmapFactory.Options();
            size.inJustDecodeBounds = true;
            BitmapFactory.decodeByteArray(bytes, 0, bytes.length, size);
            if (!"image/png".equals(size.outMimeType) || size.outWidth < 1 || size.outHeight < 1
                    || size.outWidth > EDGE || size.outHeight > EDGE) return null;
            return FilesBridge.png(BitmapFactory.decodeByteArray(bytes, 0, bytes.length));
        } catch (RuntimeException e) {
            return null;
        }
    }

    /** The middle square of a picture, read at the size it is kept in. */
    private static Bitmap square(File file) throws IOException {
        if (Build.VERSION.SDK_INT >= 28) {
            return ImageDecoder.decodeBitmap(ImageDecoder.createSource(file), (decoder, info, source) -> {
                final int w = info.getSize().getWidth();
                final int h = info.getSize().getHeight();
                final float by = EDGE / (float) Math.min(w, h);
                final int wide = Math.max(EDGE, Math.round(w * by));
                final int tall = Math.max(EDGE, Math.round(h * by));
                decoder.setTargetSize(wide, tall);
                final int left = (wide - EDGE) / 2;
                final int top = (tall - EDGE) / 2;
                decoder.setCrop(new Rect(left, top, left + EDGE, top + EDGE));
                decoder.setAllocator(ImageDecoder.ALLOCATOR_SOFTWARE);
            });
        }
        final BitmapFactory.Options size = new BitmapFactory.Options();
        size.inJustDecodeBounds = true;
        BitmapFactory.decodeFile(file.getPath(), size);
        final BitmapFactory.Options small = new BitmapFactory.Options();
        small.inSampleSize = 1;
        while (Math.min(size.outWidth, size.outHeight) / (small.inSampleSize * 2) >= EDGE) small.inSampleSize *= 2;
        return ThumbnailUtils.extractThumbnail(BitmapFactory.decodeFile(file.getPath(), small), EDGE, EDGE);
    }

    // ------------------------------------------------------------ on its way

    /** Null where all went well, else “failed” or “gone”. */
    private String send(MethodCall call) {
        try {
            final Intent send = intent(call);
            final String key = call.argument("key");
            if (key != null) {
                // A task of its own for the other app, as the system's sheet gives it.
                activity.startActivity(send.setComponent(ComponentName.unflattenFromString(key))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_DOCUMENT | Intent.FLAG_ACTIVITY_MULTIPLE_TASK));
                return null;
            }
            return deliver(send, call.argument("app"), call.argument("destination"), call.argument("name"));
        } catch (RuntimeException | IOException e) {
            return "failed";
        }
    }

    private ComponentName window(String action, String app, String type, boolean text) {
        final Intent ask = new Intent(action).setPackage(app).setType(type);
        for (ResolveInfo info : pm().queryIntentActivities(ask,
                PackageManager.MATCH_DEFAULT_ONLY | PackageManager.GET_META_DATA)) {
            final ActivityInfo a = info.activityInfo;
            if (a.exported && (!text || a.metaData != null && a.metaData.getBoolean(TAKES_TEXT))) {
                return new ComponentName(a.packageName, a.name);
            }
        }
        return null;
    }

    /** To a place inside another app: a text as it is where the app says that it takes one, else as a small file. */
    private String deliver(Intent send, String app, String destination, String name) throws IOException {
        final Uri stream = send.getParcelableExtra(Intent.EXTRA_STREAM);
        final String text = send.getStringExtra(Intent.EXTRA_TEXT);
        if (stream == null) {
            final ComponentName window = window(ACTION_SEND_TO, app, "text/plain", true);
            if (window != null) {
                activity.startActivity(new Intent(ACTION_SEND_TO).setComponent(window).setType("text/plain")
                    .putExtra(EXTRA_DESTINATION, destination).putExtra(Intent.EXTRA_TEXT, text));
                return null;
            }
        }
        final Uri file = stream != null ? stream : uriOf(textFile(text == null ? "" : text, name));
        final String type = stream != null ? send.getType()
            : file.toString().endsWith(".html") ? "text/html" : "text/plain";
        // First the app's own small dialog over our screen, else its ordinary share.
        for (String action : new String[] {ACTION_SEND_TO, Intent.ACTION_SEND}) {
            final ComponentName window = window(action, app, type, false);
            if (window == null) continue;
            // The transfer may outlive the window it began in, and with it the right to read.
            activity.grantUriPermission(app, file, Intent.FLAG_GRANT_READ_URI_PERMISSION);
            final Intent to = new Intent(action).setComponent(window).setType(type)
                .putExtra(EXTRA_DESTINATION, destination).putExtra(Intent.EXTRA_STREAM, file)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            // The system fills the clip data for its own send actions only.
            to.setClipData(ClipData.newRawUri("", file));
            activity.startActivity(to);
            return null;
        }
        return "gone";
    }

    /** An address becomes a small page that leads to it; other text stays text. Files of earlier days are cleared away. */
    private File textFile(String text, String fallback) throws IOException {
        final File root = new File(activity.getCacheDir(), "share");
        final long now = System.currentTimeMillis();
        final File[] before = root.listFiles();
        if (before != null) {
            for (File dir : before) {
                if (now - dir.lastModified() < DAY) continue;
                final File[] inside = dir.listFiles();
                if (inside != null) for (File f : inside) f.delete();
                dir.delete();
            }
        }
        final File dir = new File(root, Long.toString(now));
        dir.mkdirs();
        final String plain = text.trim();
        final boolean address = plain.matches("(?i)https?://\\S+");
        String name = address ? String.valueOf(Uri.parse(plain).getHost()) : plain.split("\n", 2)[0];
        name = name.replaceAll("[\\\\/:*?\"<>|\\p{Cntrl}]", "_").trim();
        // Whole characters, and few enough for 255 bytes of UTF-8.
        name = name.substring(0, name.offsetByCodePoints(0, Math.min(40, name.codePointCount(0, name.length()))));
        final File file = new File(dir, (name.isEmpty() ? fallback : name) + (address ? ".html" : ".txt"));
        final String link = TextUtils.htmlEncode(plain);
        final String out = !address ? text
            : "<!DOCTYPE html>\n<html><head><meta charset=\"utf-8\"><title>" + link
                + "</title><meta http-equiv=\"refresh\" content=\"0;url=" + link + "\"></head>\n<body><p><a href=\""
                + link + "\">" + link + "</a></p></body></html>\n";
        try (FileOutputStream stream = new FileOutputStream(file)) {
            stream.write(out.getBytes(StandardCharsets.UTF_8));
        }
        return file;
    }
}
