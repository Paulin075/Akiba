package com.example.akiba

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.provider.Telephony
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * Activité principale.
 *
 * FlutterFragmentActivity est exigé par local_auth (prompt biométrique).
 * Elle porte aussi le pont SMS : le récepteur dépose chaque SMS financier dans
 * la file native chiffrée [PendingSmsVault], puis prévient l'application
 * ouverte. Dart vide cette file (`consumePendingSms`) au démarrage, au retour
 * au premier plan et à l'ouverture de la page Notifications — l'opération est
 * donc retrouvée même si la notification a été effacée sans être touchée, et
 * même si `READ_SMS` n'est pas accordé (permission restreinte par Android).
 */
class MainActivity : FlutterFragmentActivity() {

    private var eventSink: EventChannel.EventSink? = null

    /** La personne a touché la notification : la page Notifications doit s'ouvrir. */
    private var openRequested = false

    /** Vrai quand le report des SMS en attente vers Dart est déjà branché. */
    private var listening = false

    /**
     * SMS reçu application ouverte : le récepteur prévient ici, sans passer par
     * la notification. Rien n'est ouvert de force : la pastille se met à jour.
     */
    private val detectedReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            forwardQueue(open = false)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        readSmsExtra(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        readSmsExtra(intent)
        val open = openRequested
        openRequested = false
        forwardQueue(open = open)
    }

    override fun onStart() {
        super.onStart()
        listenForDetection()
    }

    override fun onStop() {
        if (listening) {
            unregisterReceiver(detectedReceiver)
            listening = false
        }
        super.onStop()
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
                        val items = PendingSmsVault.drain(this)
                        val open = openRequested
                        openRequested = false
                        result.success(payload(items, open))
                    }
                    "readRecentSms" -> {
                        if (checkSelfPermission(Manifest.permission.READ_SMS) !=
                            PackageManager.PERMISSION_GRANTED) {
                            result.success(emptyList<Map<String, Any>>())
                        } else {
                            val rows = mutableListOf<Map<String, Any>>()
                            val cursor = contentResolver.query(
                                Telephony.Sms.Inbox.CONTENT_URI,
                                arrayOf(Telephony.Sms._ID, Telephony.Sms.ADDRESS,
                                    Telephony.Sms.BODY, Telephony.Sms.DATE),
                                "${Telephony.Sms.DATE} >= ?",
                                arrayOf((System.currentTimeMillis() - 30L * 24 * 60 * 60 * 1000).toString()),
                                "${Telephony.Sms.DATE} DESC"
                            )
                            cursor?.use {
                                val idCol = it.getColumnIndexOrThrow(Telephony.Sms._ID)
                                val addressCol = it.getColumnIndexOrThrow(Telephony.Sms.ADDRESS)
                                val bodyCol = it.getColumnIndexOrThrow(Telephony.Sms.BODY)
                                val dateCol = it.getColumnIndexOrThrow(Telephony.Sms.DATE)
                                while (it.moveToNext() && rows.size < 200) {
                                    rows.add(mapOf("id" to it.getString(idCol),
                                        "sender" to (it.getString(addressCol) ?: ""),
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

    private fun forwardQueue(open: Boolean) {
        val sink = eventSink ?: return
        val items = PendingSmsVault.drain(this)
        if (items.isEmpty()) return
        sink.success(payload(items, open))
    }

    private fun payload(items: List<PendingSmsVault.Item>, open: Boolean): Map<String, Any> =
        mapOf<String, Any>(
            "open" to open,
            "items" to items.map { PendingSmsVault.text(it) },
        )

    private fun listenForDetection() {
        if (listening) return
        val filter = IntentFilter(SmsReceiver.ACTION_DETECTED)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(detectedReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(detectedReceiver, filter)
        }
        listening = true
    }

    /**
     * Notification touchée : l'Intent ne sert plus qu'à savoir qu'il faut
     * ouvrir la page, le texte étant déjà dans la file. On le dépose tout de
     * même dans la file pour un Intent venu d'une version antérieure.
     */
    private fun readSmsExtra(intent: Intent?) {
        val body = intent?.getStringExtra(SmsReceiver.EXTRA_SMS_BODY)
        if (body.isNullOrBlank()) return
        val sender = intent.getStringExtra(SmsReceiver.EXTRA_SMS_SENDER).orEmpty().trim()
        PendingSmsVault.append(this, sender, body)
        openRequested = true
        intent.removeExtra(SmsReceiver.EXTRA_SMS_BODY)
        intent.removeExtra(SmsReceiver.EXTRA_SMS_SENDER)
    }

    companion object {
        private const val CHANNEL = "akiba/sms"
        private const val EVENTS = "akiba/sms_events"
    }
}
