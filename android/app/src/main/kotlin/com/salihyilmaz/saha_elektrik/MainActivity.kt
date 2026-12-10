package com.salihyilmaz.saha_elektrik

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Flutter ile köprü (kanal "saha/native"):
 *  - nativeLibDir: APK'daki yerel araçların klasörü (DWG → DXF çevirici)
 *  - takeIncomingFile: WhatsApp / Dosyalar'dan "Birlikte aç" veya "Paylaş"
 *    ile gelen DWG/DXF'in önbelleğe kopyalanmış yolu (bir kez verilir)
 */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var pending: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "saha/native").also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "nativeLibDir" -> result.success(applicationInfo.nativeLibraryDir)
                    "takeIncomingFile" -> {
                        result.success(pending)
                        pending = null
                    }
                    else -> result.notImplemented()
                }
            }
        }
        handleIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIntent(intent)
    }

    private fun handleIntent(intent: Intent?) {
        if (intent == null) return
        val uri: Uri = when (intent.action) {
            Intent.ACTION_VIEW -> intent.data
            Intent.ACTION_SEND ->
                if (Build.VERSION.SDK_INT >= 33) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
                }
            else -> null
        } ?: return
        // Aynı niyet ikinci kez işlenmesin (ekran döndürme vb.).
        intent.action = Intent.ACTION_MAIN
        Thread {
            val path = copyToCache(uri)
            runOnUiThread {
                if (path != null) {
                    pending = path
                    channel?.invokeMethod("incomingFile", null)
                }
            }
        }.start()
    }

    private fun copyToCache(uri: Uri): String? = try {
        var name = "dosya"
        if (uri.scheme == "file") {
            uri.path?.let { name = File(it).name }
        } else {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    val i = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (i >= 0) c.getString(i)?.let { name = it }
                }
            }
        }
        val dir = File(cacheDir, "incoming").apply { mkdirs() }
        val out = File(dir, name.replace(Regex("[\\\\/:*?\"<>|]"), "_"))
        val input = contentResolver.openInputStream(uri)
        if (input == null) {
            null
        } else {
            input.use { inp -> out.outputStream().use { inp.copyTo(it) } }
            out.absolutePath
        }
    } catch (e: Exception) {
        null
    }
}
