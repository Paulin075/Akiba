package com.example.akiba

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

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
        if (intent.action != ACTION_TEST) return
        val body = intent.getStringExtra(EXTRA_BODY) ?: return
        val sender = intent.getStringExtra(EXTRA_SENDER) ?: "FLOOZ"
        SmsReceiver.simulate(context, sender, body)
    }

    companion object {
        const val ACTION_TEST = "com.akiba.action.DEBUG_SMS"
        const val EXTRA_BODY = "body"
        const val EXTRA_SENDER = "sender"
    }
}
