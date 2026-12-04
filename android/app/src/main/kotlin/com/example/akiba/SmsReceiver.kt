package com.example.akiba

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import android.os.Build
import android.provider.Telephony
import android.util.Log

/**
 * Récepteur des SMS financiers (Flooz, Mixx by Yas, banques).
 *
 * Rôle strictement limité : reconnaître un SMS de dépôt/crédit ou de
 * retrait/débit, déposer le texte dans la file chiffrée [PendingSmsVault],
 * puis afficher une notification **sans montant** qui ouvre l'application sur
 * la fiche préremplie. Le montant n'est extrait qu'une fois l'application
 * ouverte (analyse Dart) ; aucune écriture comptable ici.
 */
class SmsReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Telephony.Sms.Intents.SMS_RECEIVED_ACTION) return
        val messages = Telephony.Sms.Intents.getMessagesFromIntent(intent)
            ?: return
        val body = messages.joinToString(separator = "") { it.messageBody ?: "" }
            .trim()
        if (body.isEmpty()) return
        val sender = messages.firstOrNull()?.originatingAddress ?: ""
        handle(context, sender, body)
    }

    /**
     * Détection + notification, partagées avec le banc d'essai de débogage.
     *
     * Aucune analyse Dart ni base de données : le texte voyage dans l'Intent
     * de la notification, l'application n'a pas besoin d'être ouverte.
     */
    private fun handle(context: Context, sender: String, body: String) {
        if (body.isBlank()) {
            Log.i(TAG, "corps vide, ignoré")
            return
        }
        if (!isFinancialSms(sender, body)) {
            Log.i(TAG, "expéditeur non financier, ignoré: $sender")
            return
        }
        // Le texte est mis à l'abri **avant** la notification : l'effacer, ou ne
        // jamais la toucher, ne perd plus l'opération. Rien n'est écrit en
        // clair (chiffrement AES-GCM, cf. PendingSmsVault).
        PendingSmsVault.append(context, sender, body)
        notify(context, sender, body)
        // Application ouverte : Flutter est prévenu tout de suite, sans attendre
        // un retour au premier plan (le système ne diffuse jamais ce SMS).
        context.sendBroadcast(
            Intent(ACTION_DETECTED).setPackage(context.packageName)
        )
    }

    private fun isFinancialSms(sender: String, body: String): Boolean {
        val text = "$sender $body".lowercase()
        val knownSource = SOURCES.any { text.contains(it) }
        if (!knownSource) return false
        // Sur le texte **minusculé** : les opérateurs écrivent « FCFA » en
        // capitales, et l'ancien test sensible à la casse ne les reconnaissait
        // pas (aucune notification pour un vrai SMS Flooz).
        val hasCurrency = Regex("fcfa|xof|f\\s?cfa|cfa").containsMatchIn(text)
        val hasAmount = Regex("\\d{1,3}([ .]\\d{3})+|\\d+").containsMatchIn(body)
        return hasCurrency && hasAmount
    }

    private fun notify(context: Context, sender: String, body: String) {
        if (!notificationsAllowed(context)) {
            Log.i(TAG, "notification non autorisée (permission ou réglage) " +
                ": SMS reconnu mais rien affiché")
            return
        }
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE)
            as? NotificationManager ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "SMS financiers AKIBA",
                NotificationManager.IMPORTANCE_DEFAULT
            )
            channel.description =
                "Détection Flooz, Mixx by Yas et banque. Aucun montant affiché."
            manager.createNotificationChannel(channel)
        }

        val open = Intent(context, MainActivity::class.java).apply {
            action = ACTION_OPEN
            putExtra(EXTRA_SMS_BODY, body)
            putExtra(EXTRA_SMS_SENDER, sender)
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pending = PendingIntent.getActivity(
            context,
            NOTIFICATION_ID,
            open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }
        val detected = describeTransaction(sender, body)
        val notificationBuilder = builder
            .setSmallIcon(R.drawable.ic_stat_akiba)
            .setContentTitle("${detected.first} · ${detected.second}")
            .setContentText("Touchez pour vérifier et confirmer cette opération dans AKIBA.")
            .setStyle(
                Notification.BigTextStyle()
                    .bigText("${detected.first} détecté sur ${detected.second}. " +
                        "Ouvrez AKIBA pour vérifier les détails et confirmer.")
            )
            .setCategory(Notification.CATEGORY_MESSAGE)
            .setAutoCancel(true)
            .setContentIntent(pending)
        // La grande icône est le logo du service identifié. Pour les autres
        // banques financières, on n'affiche pas un logo qui ne leur appartient pas.
        detected.third?.let { icon ->
            notificationBuilder.setLargeIcon(BitmapFactory.decodeResource(context.resources, icon))
        }
        val notification = notificationBuilder.build()
        manager.notify(NOTIFICATION_ID, notification)
        Log.i(TAG, "SMS financier reconnu, notification $NOTIFICATION_ID postée")
    }

    /** Résumé déterministe du type, sans révéler montant ni texte du SMS. */
    private fun describeTransaction(sender: String, body: String): Triple<String, String, Int?> {
        val text = "$sender $body".lowercase()
        val type = when {
            listOf("retrait", "retiré", "retire", "débit", "debit", "débité",
                "debite", "paiement", "payé", "paye", "prélèvement", "prelevement")
                .any(text::contains) -> "Retrait / paiement"
            listOf("transfert envoyé", "transfert envoye", "transfert reussi",
                "transfert réussi", "virement émis", "virement emis",
                "beneficiaire", "bénéficiaire", "envoyé", "envoye",
                "transféré", "transfere")
                .any(text::contains) -> "Transfert envoyé"
            listOf("dépôt", "depot", "reçu", "recu", "crédit", "credit",
                "crédité", "credite", "versement")
                .any(text::contains) -> "Dépôt reçu"
            else -> "Opération détectée"
        }
        val (source, icon) = when {
            text.contains("flooz") || text.contains("moov") ->
                "Moov Money" to R.drawable.logo_flooz
            text.contains("mixx") || text.contains("yas") ->
                "Mixx by Yas" to R.drawable.logo_mixx
            text.contains("orabank") -> "Orabank" to R.drawable.logo_orabank
            else -> "votre compte" to null
        }
        return Triple(type, source, icon)
    }

    private fun notificationsAllowed(context: Context): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            return false
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE)
                as? NotificationManager ?: return false
            return manager.areNotificationsEnabled()
        }
        return true
    }

    companion object {
        private const val TAG = "AKIBA_SMS"

        /**
         * Même chemin que [onReceive], appelé par le récepteur de test des
         * builds de débogage : le test se fait donc **application fermée**,
         * comme un vrai SMS, et non depuis un bouton de l'interface.
         */
        fun simulate(context: Context, sender: String, body: String) =
            SmsReceiver().handle(context, sender, body)

        const val ACTION_OPEN = "com.akiba.action.SMS_OPEN"

        /** Broadcast interne (application seulement) : un SMS attend en file. */
        const val ACTION_DETECTED = "com.akiba.action.SMS_DETECTED"
        const val EXTRA_SMS_BODY = "akiba.sms.body"
        const val EXTRA_SMS_SENDER = "akiba.sms.sender"
        const val CHANNEL_ID = "akiba_sms"
        const val NOTIFICATION_ID = 4101

        private val SOURCES = listOf(
            "flooz", "moov", "mixx", "yas",
            "orabank", "bank", "banque", "boa", "ecobank", "coris",
            "nsia", "ubs", "bsic", "attijari", "société générale",
            "societe generale", "sgci"
        )
    }
}
