package com.appdev.dotbot_native

import android.Manifest
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.location.LocationManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import android.widget.RemoteViews
import org.json.JSONObject

/** Buttons on DotBot's notifications. */
class ActionReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        val action = intent.getStringExtra("action") ?: return
        val graphId = intent.getStringExtra("graphId")
        Notifier.cancel(ctx, intent.getIntExtra("notifId", 0))
        if (action == "run" && graphId != null) {
            RunQueue.add(ctx, graphId, "Run again from a notification")
            Bridge.deliver(ctx, "triggered", null)
        } else {
            Bridge.deliver(ctx, "notifAction", mapOf("action" to action, "graphId" to graphId))
        }
    }
}

/** "When I arrive at / leave a place" (Android proximity alerts, no Google services needed). */
class PlaceReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        val graphId = intent.getStringExtra("graphId") ?: return
        val entering = intent.getBooleanExtra(LocationManager.KEY_PROXIMITY_ENTERING, true)
        val t = Triggers.all(ctx).firstOrNull { it.optString("graphId") == graphId } ?: return
        val kind = t.optString("kind")
        if ((kind == "arrive" && entering) || (kind == "leave" && !entering)) {
            val place = t.optString("place").ifEmpty { "the place" }
            Triggers.fire(ctx, graphId, if (entering) "You arrived at $place." else "You left $place.", 10 * 60_000L)
        }
    }
}

internal object Places {
    private fun pending(ctx: Context, graphId: String): PendingIntent =
        PendingIntent.getBroadcast(
            ctx, 50_000 + (graphId.hashCode() and 0xffff),
            Intent(ctx, PlaceReceiver::class.java).setAction("com.appdev.dotbot.PLACE_$graphId").putExtra("graphId", graphId),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE,
        )

    /** Sets proximity alerts for the place triggers and removes old ones. */
    fun sync(ctx: Context) {
        val lm = ctx.getSystemService(LocationManager::class.java) ?: return
        val old = Prefs.get(ctx, "place_ids").split(",").filter { it.isNotEmpty() }
        for (id in old) {
            try { lm.removeProximityAlert(pending(ctx, id)) } catch (_: Exception) {}
        }
        val places = Triggers.ofKind(ctx, "arrive", "leave").filter { it.has("lat") && it.has("lon") }
        val ok = ctx.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        val set = mutableListOf<String>()
        if (ok) {
            for (t in places) {
                val id = t.optString("graphId")
                try {
                    lm.addProximityAlert(
                        t.optDouble("lat"), t.optDouble("lon"), t.optDouble("radius", 200.0).toFloat(), -1, pending(ctx, id),
                    )
                    set.add(id)
                } catch (e: Exception) {
                    android.util.Log.w("DotBot", "Proximity alert failed", e)
                }
            }
        }
        Prefs.put(ctx, "place_ids", set.joinToString(","))
    }
}

/**
 * Reads notifications for the "Read notifications" skill and notification triggers.
 * While Android keeps it connected it also listens for charging and Wi-Fi triggers.
 */
class DotbotListener : NotificationListenerService() {
    private val main = Handler(Looper.getMainLooper())
    private var power: BroadcastReceiver? = null
    private var net: ConnectivityManager.NetworkCallback? = null
    private var onWifi = false

    companion object {
        private var live: DotbotListener? = null
        fun refresh(ctx: Context) {
            live?.let { it.main.post { it.stopWatching(); it.startWatching() } }
        }
    }

    override fun onListenerConnected() {
        live = this
        startWatching()
        Places.sync(this)
    }

    override fun onListenerDisconnected() {
        stopWatching()
        if (live === this) live = null
    }

    override fun onDestroy() {
        stopWatching()
        if (live === this) live = null
        super.onDestroy()
    }

    private fun startWatching() {
        if (Triggers.ofKind(this, "charging").isNotEmpty() && power == null) {
            power = object : BroadcastReceiver() {
                override fun onReceive(c: Context, i: Intent) {
                    for (t in Triggers.ofKind(c, "charging")) {
                        Triggers.fire(c, t.optString("graphId"), "You plugged in your phone to charge.", 5 * 60_000L)
                    }
                }
            }
            if (Build.VERSION.SDK_INT >= 33) {
                registerReceiver(power, IntentFilter(Intent.ACTION_POWER_CONNECTED), Context.RECEIVER_EXPORTED)
            } else {
                registerReceiver(power, IntentFilter(Intent.ACTION_POWER_CONNECTED))
            }
        }
        if (Triggers.ofKind(this, "wifi").isNotEmpty() && net == null) {
            val cm = getSystemService(ConnectivityManager::class.java) ?: return
            onWifi = cm.getNetworkCapabilities(cm.activeNetwork)?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true
            val cb = object : ConnectivityManager.NetworkCallback() {
                override fun onCapabilitiesChanged(n: Network, caps: NetworkCapabilities) {
                    val wifi = caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) &&
                        caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
                    main.post {
                        if (wifi && !onWifi) {
                            for (t in Triggers.ofKind(this@DotbotListener, "wifi")) {
                                Triggers.fire(this@DotbotListener, t.optString("graphId"), "Your phone connected to Wi-Fi.", 30 * 60_000L)
                            }
                        }
                        onWifi = wifi
                    }
                }

                override fun onLost(n: Network) {
                    main.post {
                        onWifi = cm.getNetworkCapabilities(cm.activeNetwork)
                            ?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true
                    }
                }
            }
            net = cb
            cm.registerDefaultNetworkCallback(cb)
        }
    }

    private fun stopWatching() {
        power?.let { try { unregisterReceiver(it) } catch (_: Exception) {} }
        power = null
        net?.let { cb ->
            try { getSystemService(ConnectivityManager::class.java)?.unregisterNetworkCallback(cb) } catch (_: Exception) {}
        }
        net = null
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        if (sbn.packageName == packageName || sbn.isOngoing) return
        val n = sbn.notification ?: return
        if ((n.flags and android.app.Notification.FLAG_GROUP_SUMMARY) != 0) return
        val ex = n.extras
        val title = ex?.getCharSequence(android.app.Notification.EXTRA_TITLE)?.toString() ?: ""
        val text = (ex?.getCharSequence(android.app.Notification.EXTRA_BIG_TEXT)
            ?: ex?.getCharSequence(android.app.Notification.EXTRA_TEXT))?.toString() ?: ""
        if (title.isBlank() && text.isBlank()) return
        val app = try {
            packageManager.getApplicationLabel(packageManager.getApplicationInfo(sbn.packageName, 0)).toString()
        } catch (_: Exception) {
            sbn.packageName
        }
        Recent.add(
            this,
            JSONObject().put("app", app).put("package", sbn.packageName).put("title", title)
                .put("text", text.take(600)).put("at", sbn.postTime),
        )
        for (t in Triggers.ofKind(this, "notification")) {
            val wantApp = t.optString("app").trim().lowercase()
            val word = t.optString("keyword").trim().lowercase()
            val appOk = wantApp.isEmpty() || app.lowercase().contains(wantApp) || sbn.packageName.lowercase().contains(wantApp)
            val wordOk = word.isEmpty() || "$title $text".lowercase().contains(word)
            if (appOk && wordOk) {
                Triggers.fire(this, t.optString("graphId"), "New notification from $app: $title — ${text.take(400)}")
            }
        }
    }
}

/** Quick Settings tile: opens DotBot ready to type. */
class AskTileService : TileService() {
    override fun onStartListening() {
        qsTile?.let {
            it.state = Tile.STATE_INACTIVE
            it.updateTile()
        }
    }

    override fun onClick() {
        val i = Bridge.launchIntent(this, "ask")
        if (Build.VERSION.SDK_INT >= 34) {
            startActivityAndCollapse(Bridge.launchPending(this, "ask", null, 9001))
        } else {
            @Suppress("DEPRECATION")
            startActivityAndCollapse(i)
        }
    }
}

/** Home-screen widget: the latest result, plus Ask and Today buttons. */
class DotbotWidget : AppWidgetProvider() {
    companion object {
        fun refresh(ctx: Context) {
            val m = AppWidgetManager.getInstance(ctx)
            val ids = m.getAppWidgetIds(ComponentName(ctx, DotbotWidget::class.java))
            if (ids.isNotEmpty()) m.updateAppWidget(ids, views(ctx))
        }

        private fun views(ctx: Context): RemoteViews {
            val v = RemoteViews(ctx.packageName, R.layout.dotbot_widget)
            v.setTextViewText(R.id.dotbot_widget_title, Prefs.get(ctx, "widget_title").ifEmpty { "DotBot" })
            v.setTextViewText(
                R.id.dotbot_widget_text,
                Prefs.get(ctx, "widget_text").ifEmpty { "Your morning brief and job results show up here." },
            )
            v.setOnClickPendingIntent(R.id.dotbot_widget_root, Bridge.launchPending(ctx, "today", null, 9101))
            v.setOnClickPendingIntent(R.id.dotbot_widget_ask, Bridge.launchPending(ctx, "ask", null, 9102))
            v.setOnClickPendingIntent(R.id.dotbot_widget_brief, Bridge.launchPending(ctx, "brief", null, 9103))
            return v
        }
    }

    override fun onUpdate(ctx: Context, m: AppWidgetManager, ids: IntArray) {
        m.updateAppWidget(ids, views(ctx))
    }
}
