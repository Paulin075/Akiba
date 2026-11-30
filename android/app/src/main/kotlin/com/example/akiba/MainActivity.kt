package com.example.akiba

import android.content.Intent
import android.Manifest
import android.content.pm.PackageManager
import android.provider.Telephony
import android.os.Bundle
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * Activité principale.
 *
 * FlutterFragmentActivity est exigé par local_auth (prompt biométrique).
 * Elle porte aussi le pont SMS : un SMS détecté hors application est déposé
 * dans l'Intent de la notification, puis remis à Dart (méthode
 * `consumePendingSms`, ou flux `akiba/sms_events` si l'application tourne
 * déjà). Aucun SMS n'est stocké sur disque.
 */
class MainActivity : FlutterFragmentActivity() {

    private var pendingSms: String? = null
    private var eventSink: EventChannel.EventSink? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        readSmsExtra(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        readSmsExtra(intent)
        val body = pendingSms
        if (body != null && eventSink != null) {
            pendingSms = null
            eventSink?.success(body)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "canReadSms" -> {
                        result.success(
                            checkSelfPermission(Manifest.permission.READ_SMS) ==
                                PackageManager.PERMISSION_GRANTED
                        )
                    }
                    "consumePendingSms" -> {
                        result.success(pendingSms)
                        pendingSms = null
                    }
                    "readRecentSms" -> {
                        if (checkSelfPermission(Manifest.permission.READ_SMS) !=
                            PackageManager.PERMISSION_GRANTED) {
                            result.success(emptyList<Map<String, Any>>())
                        } else {
                            val rows = mutableListOf<Map<String, Any>>()
                            val cursor = contentResolver.query(
                                Telephony.Sms.Inbox.CONTENT_URI,
                                arrayOf(Telephony.Sms._ID, Telephony.Sms.BODY,
                                    Telephony.Sms.DATE),
                                "${Telephony.Sms.DATE} >= ?",
                                arrayOf((System.currentTimeMillis() - 30L * 24 * 60 * 60 * 1000).toString()),
                                "${Telephony.Sms.DATE} DESC"
                            )
                            cursor?.use {
                                val idCol = it.getColumnIndexOrThrow(Telephony.Sms._ID)
                                val bodyCol = it.getColumnIndexOrThrow(Telephony.Sms.BODY)
                                val dateCol = it.getColumnIndexOrThrow(Telephony.Sms.DATE)
                                while (it.moveToNext() && rows.size < 200) {
                                    rows.add(mapOf("id" to it.getString(idCol),
                                        "body" to it.getString(bodyCol),
                                        "date" to it.getLong(dateCol)))
                                }
                            }
                            result.success(rows)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENTS)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, sink: EventChannel.EventSink?) {
                    eventSink = sink
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            })
    }

    private fun readSmsExtra(intent: Intent?) {
        val body = intent?.getStringExtra(SmsReceiver.EXTRA_SMS_BODY)
        if (body.isNullOrBlank()) return
        pendingSms = body
        intent.removeExtra(SmsReceiver.EXTRA_SMS_BODY)
    }

    companion object {
        private const val CHANNEL = "akiba/sms"
        private const val EVENTS = "akiba/sms_events"
    }
}
