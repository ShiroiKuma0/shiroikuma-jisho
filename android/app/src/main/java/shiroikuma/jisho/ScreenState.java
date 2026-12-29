package shiroikuma.jisho;

import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;

import io.flutter.plugin.common.MethodChannel;

import java.util.Map;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;

/**
 * The {@code screen_state} automation method: which dictionary entry is
 * on the screen, with a link that opens it again. Contract:
 * docs/sister-app-contract-jisho-screen-state.md.
 *
 * 自由作業盤 takes a screenshot and asks the app in front what it shows;
 * the answer is kept with the picture. For 辞書 that is the entry page
 * of a word or of a kanji — {@code kind=entry}.
 *
 * <p>It answers from what is on the screen now and starts nothing: no
 * engine, no activity. The Flutter side is asked through the channel of
 * the activity's own engine ({@code ScreenEntry} in
 * lib/src/utils/misc/screen_entry.dart) and reads the navigator's top
 * route at that moment. Anything but an entry page in front — the
 * search list, the settings, a dialog over an entry, the app in the
 * background — is {@code ERROR:no entry on the screen}, which the caller
 * reads as "no link".
 *
 * <h3>Threads</h3>
 * {@code call()} arrives on a binder thread; a method channel is used
 * on the main thread, and its reply comes back there. The question is
 * posted and the binder thread waits at most {@link #TIMEOUT_MS} ms,
 * then answers {@code ERROR:busy} rather than hold the caller.
 */
final class ScreenState {

    static final String METHOD = "screen_state";

    private static final String CHANNEL = "shiroikuma.jisho/screen_state";
    private static final long TIMEOUT_MS = 1500;
    private static final String NOTHING = "no entry on the screen";

    /** What the Flutter side may answer; anything else is dropped. */
    private static final String[] KEYS = {
        "title", "reading", "entry_kind", "language", "url",
        "from_text", "from_title", "from_link", "from_app",
    };

    /** The channel of the activity's engine; null while there is none. */
    private static volatile MethodChannel channel;
    /** Whether the activity is between onStart and onStop. */
    private static volatile boolean visible;

    private ScreenState() {}

    /** Main thread, from MainActivity. */
    static void attach(io.flutter.embedding.engine.FlutterEngine engine) {
        channel = new MethodChannel(
            engine.getDartExecutor().getBinaryMessenger(), CHANNEL);
    }

    static void detach() {
        channel = null;
        visible = false;
    }

    static void setVisible(boolean nowVisible) {
        visible = nowVisible;
    }

    /** Runs on the binder thread. */
    static Bundle call() {
        final MethodChannel asked = channel;
        if (asked == null || !visible) {
            return error(NOTHING);
        }
        final AtomicReference<Bundle> answer = new AtomicReference<>();
        final CountDownLatch done = new CountDownLatch(1);
        new Handler(Looper.getMainLooper()).post(() -> {
            try {
                asked.invokeMethod("entry", null, new MethodChannel.Result() {
                    @Override
                    public void success(Object result) {
                        answer.set(read(result));
                        done.countDown();
                    }

                    @Override
                    public void error(String code, String message, Object details) {
                        answer.set(ScreenState.error(
                            message == null ? String.valueOf(code) : message));
                        done.countDown();
                    }

                    // No entry page has been opened since the app started.
                    @Override
                    public void notImplemented() {
                        answer.set(ScreenState.error(NOTHING));
                        done.countDown();
                    }
                });
            } catch (Throwable t) {
                answer.set(error(t.getClass().getSimpleName()));
                done.countDown();
            }
        });
        try {
            if (!done.await(TIMEOUT_MS, TimeUnit.MILLISECONDS)) {
                return error("busy");
            }
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            return error("interrupted");
        }
        Bundle bundle = answer.get();
        return bundle != null ? bundle : error("no answer");
    }

    private static Bundle read(Object result) {
        if (!(result instanceof Map)) {
            return error(NOTHING);
        }
        Map<?, ?> map = (Map<?, ?>) result;
        Object title = map.get("title");
        Object url = map.get("url");
        if (!(title instanceof String) || ((String) title).isEmpty()
                || !(url instanceof String) || ((String) url).isEmpty()) {
            return error(NOTHING);
        }
        Bundle bundle = new Bundle();
        bundle.putString(AutomationProvider.KEY_RESULT, "OK");
        bundle.putString("kind", "entry");
        for (String key : KEYS) {
            Object value = map.get(key);
            if (value instanceof String) {
                bundle.putString(key, (String) value);
            }
        }
        return bundle;
    }

    private static Bundle error(String why) {
        Bundle bundle = new Bundle();
        bundle.putString(AutomationProvider.KEY_RESULT, "ERROR:" + why);
        return bundle;
    }
}
