package com.appdev.dotbot_native

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Handler
import android.os.Looper
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import org.json.JSONArray
import org.json.JSONObject

/** Small shared store for the native side (triggers, the run queue, the widget text). */
internal object Prefs {
    private const val FILE = "dotbot_native"
    fun get(ctx: Context, key: String, def: String = ""): String =
        ctx.getSharedPreferences(FILE, Context.MODE_PRIVATE).getString(key, def) ?: def

    fun put(ctx: Context, key: String, value: String) {
        ctx.getSharedPreferences(FILE, Context.MODE_PRIVATE).edit().putString(key, value).apply()
    }

    fun putNow(ctx: Context, key: String, value: String) {
        ctx.getSharedPreferences(FILE, Context.MODE_PRIVATE).edit().putString(key, value).commit()
    }
}

/** Jobs waiting to be started by the Dart side, with what started them. */
internal object RunQueue {
    @Synchronized
    fun add(ctx: Context, graphId: String, event: String) {
        val a = try { JSONArray(Prefs.get(ctx, "queue", "[]")) } catch (_: Exception) { JSONArray() }
        a.put(JSONObject().put("graphId", graphId).put("event", event).put("at", System.currentTimeMillis()))
        Prefs.putNow(ctx, "queue", a.toString())
    }

    @Synchronized
    fun take(ctx: Context): String {
        val s = Prefs.get(ctx, "queue", "[]")
        Prefs.putNow(ctx, "queue", "[]")
        return s
    }
}

/** Trigger rules set by the app: [{graphId, kind, app, keyword, lat, lon, radius, place}]. */
internal object Triggers {
    fun all(ctx: Context): List<JSONObject> {
        val a = try { JSONArray(Prefs.get(ctx, "triggers", "[]")) } catch (_: Exception) { JSONArray() }
        return (0 until a.length()).mapNotNull { a.optJSONObject(it) }
    }

    fun ofKind(ctx: Context, vararg kinds: String) = all(ctx).filter { it.optString("kind") in kinds }

    /** Queues the job and wakes the Dart side, at most once a minute per job. */
    fun fire(ctx: Context, graphId: String, event: String, minGapMs: Long = 60_000) {
        val key = "last_$graphId"
        val last = Prefs.get(ctx, key, "0").toLongOrNull() ?: 0L
        val now = System.currentTimeMillis()
        if (now - last < minGapMs) return
        Prefs.put(ctx, key, now.toString())
        RunQueue.add(ctx, graphId, event)
        Bridge.deliver(ctx, "triggered", null)
    }
}

/** Last notifications seen by the listener (newest first), for the "Read notifications" skill. */
internal object Recent {
    private const val MAX = 150

    @Synchronized
    fun add(ctx: Context, o: JSONObject) {
        val old = try { JSONArray(Prefs.get(ctx, "recent", "[]")) } catch (_: Exception) { JSONArray() }
        val a = JSONArray().put(o)
        for (i in 0 until minOf(old.length(), MAX - 1)) a.put(old.get(i))
        Prefs.put(ctx, "recent", a.toString())
    }

    fun read(ctx: Context): String = Prefs.get(ctx, "recent", "[]")
}

/** Talks to whichever Dart isolate is running jobs, or starts one in the background. */
internal object Bridge {
    private val main = Handler(Looper.getMainLooper())

    fun deliver(ctx: Context, method: String, args: Any?) {
        main.post {
            val ch = DotbotNativePlugin.runnerChannel()
            if (ch != null) {
                ch.invokeMethod(method, args)
            } else if (method == "triggered") {
                BgEngine.start(ctx)
            }
        }
    }

    fun launchIntent(ctx: Context, action: String, graphId: String? = null): Intent {
        val i = ctx.packageManager.getLaunchIntentForPackage(ctx.packageName) ?: Intent()
        i.putExtra("dotbot_action", action)
        if (graphId != null) i.putExtra("graphId", graphId)
        i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        return i
    }

    fun launchPending(ctx: Context, action: String, graphId: String?, code: Int): PendingIntent =
        PendingIntent.getActivity(
            ctx, code, launchIntent(ctx, action, graphId),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
}

/** A Dart isolate for jobs started by a trigger or a notification button while the app is closed. */
internal object BgEngine {
    private var engine: FlutterEngine? = null
    private val main = Handler(Looper.getMainLooper())

    fun start(ctx: Context) {
        val app = ctx.applicationContext
        main.post {
            if (engine != null) return@post
            try {
                val loader = FlutterInjector.instance().flutterLoader()
                if (!loader.initialized()) loader.startInitialization(app)
                loader.ensureInitializationCompleteAsync(app, null, main) {
                    if (engine == null) {
                        val e = FlutterEngine(app)
                        engine = e
                        e.dartExecutor.executeDartEntrypoint(
                            DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "dotbotBackgroundMain"),
                        )
                    }
                }
            } catch (e: Exception) {
                android.util.Log.e("DotBot", "Background start failed", e)
            }
        }
    }

    fun stop() {
        main.post {
            val e = engine
            engine = null
            try { e?.destroy() } catch (_: Exception) {}
        }
    }
}

/** DotBot's own notifications: results, failures and "needs you". */
internal object Notifier {
    const val RESULTS = "dotbot_results"
    const val ALERTS = "dotbot_alerts"

    private fun channels(ctx: Context) {
        val nm = ctx.getSystemService(NotificationManager::class.java) ?: return
        if (nm.getNotificationChannel(RESULTS) == null) {
            nm.createNotificationChannel(
                NotificationChannel(RESULTS, "Job results", NotificationManager.IMPORTANCE_DEFAULT).apply {
                    description = "Your morning brief and what finished jobs found"
                },
            )
        }
        if (nm.getNotificationChannel(ALERTS) == null) {
            nm.createNotificationChannel(
                NotificationChannel(ALERTS, "Needs you", NotificationManager.IMPORTANCE_HIGH).apply {
                    description = "A job needs your OK, is stuck or failed"
                },
            )
        }
    }

    fun show(
        ctx: Context, id: Int, title: String, text: String, alert: Boolean,
        graphId: String?, actions: List<Pair<String, String>>,
    ) {
        channels(ctx)
        val nm = ctx.getSystemService(NotificationManager::class.java) ?: return
        val b = Notification.Builder(ctx, if (alert) ALERTS else RESULTS)
            .setSmallIcon(R.drawable.ic_stat_dotbot)
            .setContentTitle(title)
            .setContentText(text.lineSequence().firstOrNull { it.isNotBlank() } ?: text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setAutoCancel(true)
            .setContentIntent(Bridge.launchPending(ctx, if (graphId == null) "today" else "open", graphId, id))
        actions.forEachIndexed { i, (action, label) ->
            val intent = Intent(ctx, ActionReceiver::class.java)
                .setAction("com.appdev.dotbot.NOTIF_$action")
                .putExtra("action", action)
                .putExtra("graphId", graphId)
                .putExtra("notifId", id)
            val pi = PendingIntent.getBroadcast(
                ctx, id * 8 + i + 1, intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            b.addAction(Notification.Action.Builder(Icon.createWithResource(ctx, R.drawable.ic_stat_dotbot), label, pi).build())
        }
        try {
            nm.notify(id, b.build())
        } catch (e: SecurityException) {
            android.util.Log.w("DotBot", "No notification permission", e)
        }
    }

    fun cancel(ctx: Context, id: Int) {
        ctx.getSystemService(NotificationManager::class.java)?.cancel(id)
    }
}
