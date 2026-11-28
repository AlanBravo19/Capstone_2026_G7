package cl.rutaalerta.rutaalerta_movil

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class DeviceSession(context: Context) {
    private val prefs = context.getSharedPreferences("sesion_telefono", Context.MODE_PRIVATE)
    private val recent = context.getSharedPreferences("destinos_privados", Context.MODE_PRIVATE)
    private val biometric = context.getSharedPreferences("vault_privado", Context.MODE_PRIVATE)
    private val alias = "rutaalerta.sesion.dispositivo"

    private fun key(create: Boolean): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        check(create)
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        return generator.generateKey()
    }

    private fun recentKey(call: MethodCall): String {
        val id = requireNotNull(call.argument<Number>("user")).toLong()
        require(id > 0)
        return "destinos.$id"
    }

    private fun readRecent(owner: String): org.json.JSONArray {
        val blob = recent.getString(owner, null) ?: return org.json.JSONArray()
        val bytes = Base64.decode(blob, Base64.NO_WRAP)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(false), GCMParameterSpec(128, bytes.copyOfRange(0,12)))
        cipher.updateAAD(owner.toByteArray())
        return org.json.JSONArray(cipher.doFinal(bytes,12,bytes.size-12).toString(Charsets.UTF_8))
    }

    private fun rememberPlace(owner: String, entry: org.json.JSONObject) {
        val list = readRecent(owner)
        val next = org.json.JSONArray().put(entry)
        val type = entry.optString("tipo")
        for(i in 0 until list.length()) {
            val old = list.getJSONObject(i)
            val duplicate = if(type.isNotEmpty()) old.optString("tipo") == type else
                !old.has("tipo") && kotlin.math.abs(old.getDouble("latitud")-entry.getDouble("latitud")) < 0.00005 &&
                  kotlin.math.abs(old.getDouble("longitud")-entry.getDouble("longitud")) < 0.00005
            if (!duplicate && next.length()<8) next.put(old)
        }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE,key(true))
        cipher.updateAAD(owner.toByteArray())
        val encrypted = cipher.iv + cipher.doFinal(next.toString().toByteArray())
        check(recent.edit().putString(owner,Base64.encodeToString(encrypted,Base64.NO_WRAP)).commit())
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "recentPlaces" -> result.success(readRecent(recentKey(call)).toString())
                "clearRecentPlaces" -> { check(recent.edit().remove(recentKey(call)).commit()); result.success(null) }
                "rememberPlace" -> {
                    rememberPlace(recentKey(call), org.json.JSONObject(requireNotNull(call.argument<String>("entry"))))
                    result.success(null)
                }
                "clear" -> { check(prefs.edit().clear().commit()); result.success(null) }
                "save" -> {
                    val token = requireNotNull(call.argument<String>("token"))
                    require(token.isNotBlank())
                    if (!biometric.contains("blob")) {
                        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                        cipher.init(Cipher.ENCRYPT_MODE, key(true))
                        val bytes = cipher.doFinal(token.toByteArray(Charsets.UTF_8))
                        check(prefs.edit().putString("iv", Base64.encodeToString(cipher.iv, Base64.NO_WRAP))
                            .putString("blob", Base64.encodeToString(bytes, Base64.NO_WRAP)).commit())
                    }
                    result.success(null)
                }
                "read" -> {
                    val blob = prefs.getString("blob", null)
                    if (blob == null || biometric.contains("blob")) { result.success(null); return }
                    val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                    cipher.init(Cipher.DECRYPT_MODE, key(false), GCMParameterSpec(128, Base64.decode(prefs.getString("iv", null), Base64.NO_WRAP)))
                    result.success(cipher.doFinal(Base64.decode(blob, Base64.NO_WRAP)).toString(Charsets.UTF_8))
                }
                else -> result.notImplemented()
            }
        } catch (_: Exception) {
            result.error("device_session", "Android no pudo abrir o guardar la sesión en este teléfono.", null)
        }
    }
}
