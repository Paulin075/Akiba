package com.example.akiba

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.security.KeyStore
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * File native des SMS financiers reconnus, en attente de confirmation.
 *
 * Le récepteur dépose le texte **au moment de la réception** : effacer la
 * notification, ou ne jamais la toucher, ne perd donc plus l'opération. Flutter
 * la vide (`consumePendingSms`) au démarrage, au retour au premier plan et à
 * l'ouverture de la page Notifications.
 *
 * Aucun texte en clair n'est écrit sur le disque : la file est chiffrée en
 * AES-256-GCM avec une clé non exportable du Keystore Android, dans les
 * préférences privées de l'application. Elle est vidée dès qu'elle est remise à
 * Dart, plafonnée à [MAX_ITEMS] entrées et oublie tout au-delà de [MAX_AGE_MS],
 * comme la file affichée.
 */
internal object PendingSmsVault {

    private const val TAG = "AKIBA_SMS"
    private const val PREFS = "akiba_pending_sms"
    private const val PREF_KEY = "queue_sealed"
    private const val KEYSTORE = "AndroidKeyStore"
    private const val ALIAS = "akiba_sms_queue"
    private const val TRANSFORM = "AES/GCM/NoPadding"

    private const val MAX_ITEMS = 20
    private const val MAX_AGE_MS = 7L * 24 * 60 * 60 * 1000

    data class Item(val id: String, val sender: String, val body: String, val at: Long)

    /** Texte remis à Dart : l'expéditeur est ajouté quand la marque n'y figure pas. */
    fun text(item: Item): String {
        val sender = item.sender.trim()
        val body = item.body.trim()
        if (sender.isEmpty() || body.contains(sender, ignoreCase = true)) return body
        return "$sender\n$body"
    }

    /** Enregistre un SMS reconnu. Un même texte n'est jamais mis deux fois. */
    @Synchronized
    fun append(context: Context, sender: String, body: String) {
        val text = body.trim()
        if (text.isEmpty()) return
        val now = System.currentTimeMillis()
        val items = read(context).filter { now - it.at <= MAX_AGE_MS }.toMutableList()
        if (items.any { it.body.trim() == text }) return
        items.add(0, Item(UUID.randomUUID().toString(), sender.trim(), text, now))
        write(context, items.take(MAX_ITEMS))
    }

    /** Remet les SMS en attente (du plus ancien au plus récent) et vide la file. */
    @Synchronized
    fun drain(context: Context): List<Item> {
        val now = System.currentTimeMillis()
        val items = read(context)
            .filter { now - it.at <= MAX_AGE_MS }
            .sortedBy { it.at }
        write(context, emptyList())
        return items
    }

    private fun read(context: Context): List<Item> {
        val sealed = prefs(context).getString(PREF_KEY, null) ?: return emptyList()
        val payload = open(sealed) ?: return emptyList()
        return try {
            val array = JSONArray(payload)
            buildList {
                for (index in 0 until array.length()) {
                    val row = array.optJSONObject(index) ?: continue
                    val body = row.optString("body").trim()
                    if (body.isEmpty()) continue
                    add(
                        Item(
                            id = row.optString("id").ifEmpty { UUID.randomUUID().toString() },
                            sender = row.optString("sender"),
                            body = body,
                            at = row.optLong("at", System.currentTimeMillis()),
                        )
                    )
                }
            }
        } catch (t: Throwable) {
            Log.w(TAG, "file en attente illisible, remise a zero", t)
            emptyList()
        }
    }

    private fun write(context: Context, items: List<Item>) {
        val prefs = prefs(context)
        if (items.isEmpty()) {
            prefs.edit().remove(PREF_KEY).apply()
            return
        }
        val array = JSONArray()
        for (item in items) {
            array.put(
                JSONObject()
                    .put("id", item.id)
                    .put("sender", item.sender)
                    .put("body", item.body)
                    .put("at", item.at)
            )
        }
        val sealed = seal(array.toString()) ?: return
        prefs.edit().putString(PREF_KEY, sealed).apply()
    }

    private fun prefs(context: Context) =
        context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    /** Clé AES du Keystore : elle ne sort pas du trousseau du téléphone. */
    private fun key(): SecretKey {
        val store = KeyStore.getInstance(KEYSTORE).apply { load(null) }
        (store.getEntry(ALIAS, null) as? KeyStore.SecretKeyEntry)?.let { return it.secretKey }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE)
        generator.init(
            KeyGenParameterSpec.Builder(
                ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .build()
        )
        return generator.generateKey()
    }

    private fun seal(payload: String): String? = try {
        val cipher = Cipher.getInstance(TRANSFORM)
        cipher.init(Cipher.ENCRYPT_MODE, key())
        val iv = Base64.encodeToString(cipher.iv, Base64.NO_WRAP)
        val data = Base64.encodeToString(
            cipher.doFinal(payload.toByteArray(Charsets.UTF_8)),
            Base64.NO_WRAP,
        )
        "$iv:$data"
    } catch (t: Throwable) {
        // Sans chiffrement, rien n'est écrit : jamais de SMS en clair sur disque.
        Log.w(TAG, "chiffrement de la file impossible, texte non conserve", t)
        null
    }

    private fun open(sealed: String): String? = try {
        val parts = sealed.split(":", limit = 2)
        if (parts.size != 2) {
            null
        } else {
            val cipher = Cipher.getInstance(TRANSFORM)
            cipher.init(
                Cipher.DECRYPT_MODE,
                key(),
                GCMParameterSpec(128, Base64.decode(parts[0], Base64.NO_WRAP)),
            )
            String(
                cipher.doFinal(Base64.decode(parts[1], Base64.NO_WRAP)),
                Charsets.UTF_8,
            )
        }
    } catch (t: Throwable) {
        Log.w(TAG, "dechiffrement de la file impossible", t)
        null
    }
}
