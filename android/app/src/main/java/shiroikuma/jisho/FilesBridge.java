package shiroikuma.jisho;

import android.Manifest;
import android.app.Activity;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Canvas;
import android.graphics.drawable.Drawable;
import android.media.MediaMetadataRetriever;
import android.media.ThumbnailUtils;
import android.net.Uri;
import android.os.Build;
import android.os.Environment;
import android.os.Handler;
import android.os.Looper;
import android.os.StatFs;
import android.os.storage.StorageManager;
import android.os.storage.StorageVolume;
import android.provider.Settings;
import android.util.Size;

import androidx.annotation.NonNull;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;

/**
 * What the file dialog cannot learn from Dart: whether the app may see all
 * files and the way to the system's page for it, the storages with their
 * names, how full one is, and the small picture of a file for its tile.
 *
 * Channel: {@code shiroikuma.jisho/files}.
 */
public final class FilesBridge {
    private static final int EDGE = 360;

    private final Activity activity;
    private final ExecutorService worker = Executors.newFixedThreadPool(2);
    private final Handler main = new Handler(Looper.getMainLooper());

    FilesBridge(Activity activity) {
        this.activity = activity;
    }

    void register(@NonNull FlutterEngine engine) {
        new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), "shiroikuma.jisho/files")
            .setMethodCallHandler((call, result) -> {
                switch (call.method) {
                    case "allowed":
                        result.success(allowed());
                        break;
                    case "askable":
                        result.success(Build.VERSION.SDK_INT >= 30);
                        break;
                    case "openAccess":
                        result.success(openAccess());
                        break;
                    case "volumes":
                        result.success(volumes());
                        break;
                    case "space": {
                        final String path = call.argument("path");
                        worker.execute(() -> {
                            final long[] space = space(path);
                            main.post(() -> result.success(space));
                        });
                        break;
                    }
                    case "thumbnail": {
                        final String path = call.argument("path");
                        worker.execute(() -> {
                            final byte[] picture = thumbnail(path);
                            main.post(() -> result.success(picture));
                        });
                        break;
                    }
                    default:
                        result.notImplemented();
                }
            });
    }

    private boolean allowed() {
        if (Build.VERSION.SDK_INT >= 30) return Environment.isExternalStorageManager();
        return activity.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE)
            == PackageManager.PERMISSION_GRANTED;
    }

    private boolean openAccess() {
        if (Build.VERSION.SDK_INT < 30) return false;
        final Intent own = new Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
            Uri.parse("package:" + activity.getPackageName()));
        for (Intent page : new Intent[] {own, new Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION)}) {
            try {
                activity.startActivity(page);
                return true;
            } catch (RuntimeException e) {
                // That page is missing on this phone: the next one.
            }
        }
        return false;
    }

    /** The mounted storages, the phone's own first; its name is left to Dart, which knows the app's language. */
    private List<Map<String, Object>> volumes() {
        final List<Map<String, Object>> out = new ArrayList<>();
        if (Build.VERSION.SDK_INT >= 30) {
            for (StorageVolume v : activity.getSystemService(StorageManager.class).getStorageVolumes()) {
                final File root = v.getDirectory();
                final String state = v.getState();
                if (root == null || !(Environment.MEDIA_MOUNTED.equals(state)
                        || Environment.MEDIA_MOUNTED_READ_ONLY.equals(state))) continue;
                final Map<String, Object> one = new HashMap<>();
                one.put("path", root.getPath());
                one.put("primary", v.isPrimary());
                one.put("label", v.getDescription(activity));
                out.add(v.isPrimary() ? 0 : out.size(), one);
            }
        }
        if (out.isEmpty()) {
            final Map<String, Object> own = new HashMap<>();
            own.put("path", Environment.getExternalStorageDirectory().getPath());
            own.put("primary", true);
            own.put("label", "");
            out.add(own);
        }
        return out;
    }

    private static long[] space(String path) {
        try {
            final StatFs stat = new StatFs(path);
            return new long[] {stat.getTotalBytes(), stat.getAvailableBytes()};
        } catch (RuntimeException e) {
            return new long[] {0, 0};
        }
    }

    /** A picture or a video as it looks, a package by its icon; null where there is none. */
    private byte[] thumbnail(String path) {
        try {
            final String ending = path.substring(path.lastIndexOf('.') + 1).toLowerCase(Locale.ROOT);
            final Bitmap picture;
            if ("apk".equals(ending)) {
                final PackageManager pm = activity.getPackageManager();
                final PackageInfo info = pm.getPackageArchiveInfo(path, 0);
                if (info == null || info.applicationInfo == null) return null;
                final ApplicationInfo app = info.applicationInfo;
                app.sourceDir = path;
                app.publicSourceDir = path;
                return png(draw(app.loadIcon(pm), 192));
            } else if (isVideo(ending)) {
                picture = video(path);
            } else {
                picture = image(path);
            }
            if (picture == null) return null;
            final ByteArrayOutputStream out = new ByteArrayOutputStream();
            // A picture that is see-through stays so.
            picture.compress(picture.hasAlpha() ? Bitmap.CompressFormat.PNG : Bitmap.CompressFormat.JPEG, 85, out);
            return out.toByteArray();
        } catch (Exception | OutOfMemoryError e) {
            return null;
        }
    }

    private static boolean isVideo(String ending) {
        switch (ending) {
            case "mp4": case "mkv": case "webm": case "mov": case "avi": case "3gp": case "m4v":
            case "flv": case "wmv": case "mpg": case "mpeg": case "ts": case "m2ts": case "ogv": case "vob":
                return true;
            default:
                return false;
        }
    }

    private static Bitmap video(String path) throws Exception {
        if (Build.VERSION.SDK_INT >= 29) {
            return ThumbnailUtils.createVideoThumbnail(new File(path), new Size(EDGE, EDGE), null);
        }
        final MediaMetadataRetriever reader = new MediaMetadataRetriever();
        try {
            reader.setDataSource(path);
            final Bitmap frame = reader.getFrameAtTime();
            return frame == null ? null : ThumbnailUtils.extractThumbnail(frame, EDGE, EDGE);
        } finally {
            reader.release();
        }
    }

    private static Bitmap image(String path) {
        if (Build.VERSION.SDK_INT >= 29) {
            try {
                return ThumbnailUtils.createImageThumbnail(new File(path), new Size(EDGE, EDGE), null);
            } catch (Exception e) {
                // Not every kind is known to the system's own maker.
            }
        }
        final BitmapFactory.Options size = new BitmapFactory.Options();
        size.inJustDecodeBounds = true;
        BitmapFactory.decodeFile(path, size);
        final BitmapFactory.Options small = new BitmapFactory.Options();
        small.inSampleSize = 1;
        while (size.outWidth / (small.inSampleSize * 2) >= EDGE
                && size.outHeight / (small.inSampleSize * 2) >= EDGE) small.inSampleSize *= 2;
        return BitmapFactory.decodeFile(path, small);
    }

    static Bitmap draw(Drawable icon, int edge) {
        final Bitmap out = Bitmap.createBitmap(edge, edge, Bitmap.Config.ARGB_8888);
        icon.setBounds(0, 0, edge, edge);
        icon.draw(new Canvas(out));
        return out;
    }

    static byte[] png(Bitmap picture) {
        final ByteArrayOutputStream out = new ByteArrayOutputStream();
        picture.compress(Bitmap.CompressFormat.PNG, 100, out);
        return out.toByteArray();
    }
}
