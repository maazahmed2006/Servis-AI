package com.example.chatbotui

import android.content.Context
import android.telephony.TelephonyManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // SIM and network country for the on-device dialing choice
        // (lib/services/dialing_region.dart). Needs no permission.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, TELEPHONY_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getCountryIso" -> {
                        val tm = try {
                            getSystemService(Context.TELEPHONY_SERVICE) as? TelephonyManager
                        } catch (e: Exception) {
                            null
                        }
                        result.success(
                            mapOf(
                                "sim" to isoOrNull { tm?.simCountryIso },
                                "network" to isoOrNull { tm?.networkCountryIso },
                            )
                        )
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /// Upper-case ISO alpha-2 code, or null when empty, malformed or unreadable.
    private fun isoOrNull(read: () -> String?): String? = try {
        read()?.trim()?.uppercase(Locale.ROOT)?.takeIf {
            it.length == 2 && it.all { ch -> ch in 'A'..'Z' }
        }
    } catch (e: Exception) {
        null
    }

    companion object {
        private const val TELEPHONY_CHANNEL = "servis_ai/telephony"
    }
}
