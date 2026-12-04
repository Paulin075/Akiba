package com.example.akiba

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.os.Build

/**
 * Banc d'essai des SMS financiers, **builds de débogage uniquement**.
 *
 * Il est déclaré dans `src/debug/AndroidManifest.xml` (jamais dans la version
 * publiée) et n'est joignable qu'avec l'action ci-dessous. Il fait exactement
 * ce que fait le vrai récepteur : détection + notification, sans que
 * l'application soit ouverte. C'est la seule façon de prouver le
 * fonctionnement « application fermée » avec un téléphone réel, Android
 * interdisant à `adb` d'émettre le broadcast protégé SMS_RECEIVED.
 *
 *     adb shell am broadcast -a com.akiba.action.DEBUG_SMS \
 *         -p com.akiba.app --es body "Flooz : vous avez recu 25000 FCFA."
 */
class DebugSmsReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == ACTION_APP_NOTIFICATION) {
            showWelcome(context)
            return
        }
        if (intent.action != ACTION_TEST) return
        val body = intent.getStringExtra(EXTRA_BODY) ?: return
        val sender = intent.getStringExtra(EXTRA_SENDER) ?: "FLOOZ"
        SmsReceiver.simulate(context, sender, body)
    }

    companion object {
        const val ACTION_TEST = "com.akiba.action.DEBUG_SMS"
        const val ACTION_APP_NOTIFICATION = "com.akiba.action.DEBUG_APP_NOTIFICATION"
        const val EXTRA_BODY = "body"
        const val EXTRA_SENDER = "sender"

        private fun showWelcome(context: Context) {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE)
                as? NotificationManager ?: return
            val channelId = "akiba_accueil"
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                manager.createNotificationChannel(
                    NotificationChannel(channelId, "AKIBA", NotificationManager.IMPORTANCE_DEFAULT)
                )
            }
            val title = "Bienvenue dans AKIBA"
            val body = "Bienvenue ! Votre espace est prêt. Touchez le cochon pour " +
                "enregistrer votre première ligne ; vos chiffres restent privés et chiffrés."
            val open = PendingIntent.getActivity(
                context,
                900,
                Intent(context, MainActivity::class.java).apply {
                    flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                },
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, channelId)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }
            manager.notify(
                900,
                builder.setSmallIcon(R.drawable.ic_stat_akiba)
                    .setContentTitle(title)
                    .setContentText(body)
                    .setStyle(Notification.BigTextStyle().bigText(body).setBigContentTitle(title))
                    .setContentIntent(open)
                    .setAutoCancel(true)
                    .build()
            )
        }
    }
}
