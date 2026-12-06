package com.appdev.dotbot_native

import android.Manifest
import android.app.Activity
import android.app.StatusBarManager
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.drawable.Icon
import android.net.Uri
import android.os.Build
import android.provider.CalendarContract
import android.provider.ContactsContract
import android.provider.Settings
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.util.Calendar

class DotbotNativePlugin : FlutterPlugin, MethodChannel.MethodCallHandler, ActivityAware,
    PluginRegistry.NewIntentListener, PluginRegistry.RequestPermissionsResultListener {

    private var channel: MethodChannel? = null
    private lateinit var ctx: Context
    private var activity: Activity? = null
    private var binding: ActivityPluginBinding? = null
    private var runner = false
    private var pendingPermission: MethodChannel.Result? = null
    private var pendingLaunch: Map<String, Any?>? = null

    companion object {
        private val instances = mutableListOf<DotbotNativePlugin>()

        /** The channel of the newest Dart isolate that runs jobs (the app, or a background run). */
        fun runnerChannel(): MethodChannel? = instances.lastOrNull { it.runner }?.channel

        private const val PERMISSION_CODE = 7341
    }

    // ---------------- engine ----------------

    override fun onAttachedToEngine(b: FlutterPlugin.FlutterPluginBinding) {
        ctx = b.applicationContext
        channel = MethodChannel(b.binaryMessenger, "dotbot/native").also { it.setMethodCallHandler(this) }
        instances.add(this)
    }

    override fun onDetachedFromEngine(b: FlutterPlugin.FlutterPluginBinding) {
        instances.remove(this)
        channel?.setMethodCallHandler(null)
        channel = null
    }

    // ---------------- activity ----------------

    override fun onAttachedToActivity(b: ActivityPluginBinding) {
        activity = b.activity
        binding = b
        b.addOnNewIntentListener(this)
        b.addRequestPermissionsResultListener(this)
        pendingLaunch = parseLaunch(b.activity.intent)
    }

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()
    override fun onReattachedToActivityForConfigChanges(b: ActivityPluginBinding) {
        activity = b.activity
        binding = b
        b.addOnNewIntentListener(this)
        b.addRequestPermissionsResultListener(this)
    }

    override fun onDetachedFromActivity() {
        binding?.removeOnNewIntentListener(this)
        binding?.removeRequestPermissionsResultListener(this)
        binding = null
        activity = null
    }

    override fun onNewIntent(intent: Intent): Boolean {
        val l = parseLaunch(intent) ?: return false
        channel?.invokeMethod("launch", l)
        return false
    }

    /** Share sheet, text selection, assistant key, widget, tile, shortcuts and notifications open the app here. */
    private fun parseLaunch(intent: Intent?): Map<String, Any?>? {
        if (intent == null || intent.getBooleanExtra("dotbot_seen", false)) return null
        val out: Map<String, Any?>? = when {
            intent.action == Intent.ACTION_SEND -> {
                val text = listOfNotNull(
                    intent.getStringExtra(Intent.EXTRA_SUBJECT),
                    intent.getStringExtra(Intent.EXTRA_TEXT),
                ).joinToString("\n").trim()
                if (text.isEmpty()) null else mapOf("action" to "share", "text" to text)
            }
            intent.action == Intent.ACTION_PROCESS_TEXT -> {
                val text = intent.getCharSequenceExtra(Intent.EXTRA_PROCESS_TEXT)?.toString()?.trim() ?: ""
                if (text.isEmpty()) null else mapOf("action" to "share", "text" to text)
            }
            intent.action == Intent.ACTION_ASSIST || intent.action == "android.intent.action.VOICE_COMMAND" ->
                mapOf("action" to "ask")
            intent.hasExtra("dotbot_action") ->
                mapOf("action" to intent.getStringExtra("dotbot_action"), "graphId" to intent.getStringExtra("graphId"))
            else -> null
        }
        if (out != null) intent.putExtra("dotbot_seen", true)
        return out
    }

    // ---------------- permissions ----------------

    private fun granted(p: String) = ctx.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED

    override fun onRequestPermissionsResult(code: Int, perms: Array<out String>, results: IntArray): Boolean {
        if (code != PERMISSION_CODE) return false
        val r = pendingPermission
        pendingPermission = null
        r?.success(results.isNotEmpty() && results.all { it == PackageManager.PERMISSION_GRANTED })
        return true
    }

    private fun mapPermission(name: String): String? = when (name) {
        "calendar" -> Manifest.permission.READ_CALENDAR
        "contacts" -> Manifest.permission.READ_CONTACTS
        "sms" -> Manifest.permission.READ_SMS
        "location" -> Manifest.permission.ACCESS_FINE_LOCATION
        "backgroundLocation" -> Manifest.permission.ACCESS_BACKGROUND_LOCATION
        "notifications" -> if (Build.VERSION.SDK_INT >= 33) Manifest.permission.POST_NOTIFICATIONS else null
        else -> null
    }

    private fun hasNotificationAccess(): Boolean {
        val s = Settings.Secure.getString(ctx.contentResolver, "enabled_notification_listeners") ?: return false
        return s.split(":").any { ComponentName.unflattenFromString(it)?.packageName == ctx.packageName }
    }

    // ---------------- calls from Dart ----------------

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "registerRunner" -> {
                    runner = call.argument<Boolean>("on") ?: true
                    result.success(null)
                }
                "takeLaunch" -> {
                    result.success(pendingLaunch)
                    pendingLaunch = null
                }
                "takeQueue" -> result.success(RunQueue.take(ctx))
                "setTriggers" -> {
                    Prefs.putNow(ctx, "triggers", call.argument<String>("json") ?: "[]")
                    Places.sync(ctx)
                    DotbotListener.refresh(ctx)
                    result.success(null)
                }
                "finishBackground" -> {
                    runner = false
                    BgEngine.stop()
                    result.success(null)
                }
                "notify" -> {
                    @Suppress("UNCHECKED_CAST")
                    val acts = (call.argument<List<Map<String, String>>>("actions") ?: emptyList())
                        .map { (it["id"] ?: "") to (it["label"] ?: "") }
                    Notifier.show(
                        ctx,
                        call.argument<Int>("id") ?: 1,
                        call.argument<String>("title") ?: "DotBot",
                        call.argument<String>("text") ?: "",
                        call.argument<Boolean>("alert") ?: false,
                        call.argument<String>("graphId"),
                        acts,
                    )
                    result.success(null)
                }
                "cancelNotification" -> {
                    Notifier.cancel(ctx, call.argument<Int>("id") ?: 0)
                    result.success(null)
                }
                "hasPermission" -> {
                    val p = mapPermission(call.argument<String>("name") ?: "")
                    result.success(p == null || granted(p))
                }
                "requestPermission" -> {
                    val p = mapPermission(call.argument<String>("name") ?: "")
                    val a = activity
                    when {
                        p == null || granted(p) -> result.success(true)
                        a == null || pendingPermission != null -> result.success(false)
                        else -> {
                            pendingPermission = result
                            a.requestPermissions(arrayOf(p!!), PERMISSION_CODE)
                        }
                    }
                }
                "hasNotificationAccess" -> result.success(hasNotificationAccess())
                "openNotificationAccess" -> {
                    val i = if (Build.VERSION.SDK_INT >= 30) {
                        Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS).putExtra(
                            Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME,
                            ComponentName(ctx, DotbotListener::class.java).flattenToString(),
                        )
                    } else {
                        Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
                    }
                    start(i, Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                    result.success(null)
                }
                "openAppSettings" -> {
                    start(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${ctx.packageName}")), null)
                    result.success(null)
                }
                "openAssistantSettings" -> {
                    start(Intent(Settings.ACTION_VOICE_INPUT_SETTINGS), Intent(Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS))
                    result.success(null)
                }
                "recentNotifications" -> result.success(Recent.read(ctx))
                "calendar" -> result.success(calendar(call.argument<Int>("days") ?: 1))
                "contacts" -> result.success(contacts(call.argument<String>("name") ?: ""))
                "sms" -> result.success(sms(call.argument<Int>("count") ?: 10))
                "updateWidget" -> {
                    Prefs.put(ctx, "widget_title", call.argument<String>("title") ?: "")
                    Prefs.put(ctx, "widget_text", call.argument<String>("text") ?: "")
                    DotbotWidget.refresh(ctx)
                    result.success(null)
                }
                "pinWidget" -> {
                    val m = ctx.getSystemService(AppWidgetManager::class.java)
                    val ok = m != null && m.isRequestPinAppWidgetSupported &&
                        m.requestPinAppWidget(ComponentName(ctx, DotbotWidget::class.java), null, null)
                    result.success(ok)
                }
                "addTile" -> {
                    val a = activity
                    if (Build.VERSION.SDK_INT >= 33 && a != null) {
                        val sbm = a.getSystemService(StatusBarManager::class.java)
                        sbm.requestAddTileService(
                            ComponentName(ctx, AskTileService::class.java), "Ask DotBot",
                            Icon.createWithResource(ctx, R.drawable.ic_stat_dotbot), a.mainExecutor,
                        ) { }
                        result.success(true)
                    } else {
                        result.success(false)
                    }
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("native", e.message ?: e.toString(), null)
        }
    }

    private fun start(i: Intent, fallback: Intent?) {
        val c: Context = activity ?: ctx
        if (activity == null) i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            c.startActivity(i)
        } catch (_: Exception) {
            if (fallback != null) {
                if (activity == null) fallback.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                try { c.startActivity(fallback) } catch (_: Exception) {}
            }
        }
    }

    // ---------------- phone data ----------------

    /** Events from the start of today for [days] days. */
    private fun calendar(days: Int): List<Map<String, Any?>> {
        if (!granted(Manifest.permission.READ_CALENDAR)) throw SecurityException("Calendar permission not granted.")
        val start = Calendar.getInstance().apply {
            set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
        }.timeInMillis
        val end = start + days.coerceIn(1, 31) * 86_400_000L
        val uri = CalendarContract.Instances.CONTENT_URI.buildUpon().also {
            ContentUris.appendId(it, start)
            ContentUris.appendId(it, end)
        }.build()
        val cols = arrayOf(
            CalendarContract.Instances.TITLE,
            CalendarContract.Instances.BEGIN,
            CalendarContract.Instances.END,
            CalendarContract.Instances.ALL_DAY,
            CalendarContract.Instances.EVENT_LOCATION,
            CalendarContract.Instances.CALENDAR_DISPLAY_NAME,
        )
        val out = mutableListOf<Map<String, Any?>>()
        ctx.contentResolver.query(uri, cols, null, null, "${CalendarContract.Instances.BEGIN} ASC")?.use { c ->
            while (c.moveToNext() && out.size < 100) {
                out.add(
                    mapOf(
                        "title" to (c.getString(0) ?: ""),
                        "begin" to c.getLong(1),
                        "end" to c.getLong(2),
                        "allDay" to (c.getInt(3) == 1),
                        "location" to (c.getString(4) ?: ""),
                        "calendar" to (c.getString(5) ?: ""),
                    ),
                )
            }
        }
        return out
    }

    private fun contacts(name: String): List<Map<String, Any?>> {
        if (!granted(Manifest.permission.READ_CONTACTS)) throw SecurityException("Contacts permission not granted.")
        val people = linkedMapOf<String, MutableMap<String, Any?>>()
        fun person(n: String) = people.getOrPut(n) { mutableMapOf("name" to n, "phones" to mutableListOf<String>(), "emails" to mutableListOf<String>()) }
        val like = "%${name.trim()}%"
        ctx.contentResolver.query(
            ContactsContract.CommonDataKinds.Phone.CONTENT_URI,
            arrayOf(ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME, ContactsContract.CommonDataKinds.Phone.NUMBER),
            "${ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME} LIKE ?", arrayOf(like), null,
        )?.use { c ->
            while (c.moveToNext() && people.size < 10) {
                @Suppress("UNCHECKED_CAST")
                (person(c.getString(0) ?: "")["phones"] as MutableList<String>).add(c.getString(1) ?: "")
            }
        }
        ctx.contentResolver.query(
            ContactsContract.CommonDataKinds.Email.CONTENT_URI,
            arrayOf(ContactsContract.CommonDataKinds.Email.DISPLAY_NAME, ContactsContract.CommonDataKinds.Email.ADDRESS),
            "${ContactsContract.CommonDataKinds.Email.DISPLAY_NAME} LIKE ?", arrayOf(like), null,
        )?.use { c ->
            while (c.moveToNext() && people.size < 10) {
                @Suppress("UNCHECKED_CAST")
                (person(c.getString(0) ?: "")["emails"] as MutableList<String>).add(c.getString(1) ?: "")
            }
        }
        return people.values.toList()
    }

    private fun sms(count: Int): List<Map<String, Any?>> {
        if (!granted(Manifest.permission.READ_SMS)) throw SecurityException("SMS permission not granted.")
        val out = mutableListOf<Map<String, Any?>>()
        ctx.contentResolver.query(
            Uri.parse("content://sms/inbox"), arrayOf("address", "body", "date"), null, null, "date DESC",
        )?.use { c ->
            while (c.moveToNext() && out.size < count.coerceIn(1, 100)) {
                out.add(mapOf("from" to (c.getString(0) ?: ""), "body" to (c.getString(1) ?: ""), "date" to c.getLong(2)))
            }
        }
        return out
    }
}
