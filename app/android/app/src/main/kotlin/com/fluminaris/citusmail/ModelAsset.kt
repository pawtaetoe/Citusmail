// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

package com.fluminaris.citusmail

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.FlutterInjector
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException

/**
 * Where the bundled embedding model is (lib/src/services/embedding_model.dart):
 * the asset is stored uncompressed in the APK (noCompress in build.gradle),
 * so Dart's background isolates read it straight from the APK file at its
 * offset. Only the location crosses the channel, never the 15 MB. Should the
 * asset ever be compressed, it is copied once (off the main thread) to the
 * app's own no-backup storage and read from there.
 */
object ModelAsset {
    private const val CHANNEL = "citusmail/model"

    fun register(messenger: BinaryMessenger, context: Context) {
        val app = context.applicationContext
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            val asset = call.arguments as? String
            if (call.method != "locate" || asset == null) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val key = FlutterInjector.instance().flutterLoader().getLookupKeyForAsset(asset)
            val inApk = inApk(app, key)
            if (inApk != null) {
                result.success(inApk)
                return@setMethodCallHandler
            }
            val main = Handler(Looper.getMainLooper())
            Thread {
                val copy = copied(app, key, asset)
                main.post { result.success(copy) }
            }.start()
        }
    }

    /** The APK, the offset and the length of [key] when stored uncompressed. */
    private fun inApk(context: Context, key: String): Map<String, Any>? = try {
        context.assets.openFd(key).use { fd ->
            mapOf(
                "path" to context.applicationInfo.sourceDir,
                "offset" to fd.startOffset,
                "length" to fd.length,
            )
        }
    } catch (e: IOException) {
        null
    }

    /** [key] copied to the app's no-backup storage, once. */
    private fun copied(context: Context, key: String, asset: String): Map<String, Any>? = try {
        val copy = File(context.noBackupFilesDir, "models/${File(asset).name}")
        if (!copy.exists()) {
            copy.parentFile?.mkdirs()
            val part = File(copy.path + ".part")
            context.assets.open(key).use { input ->
                part.outputStream().use { input.copyTo(it) }
            }
            part.renameTo(copy)
        }
        mapOf("path" to copy.path, "offset" to 0L, "length" to copy.length())
    } catch (e: IOException) {
        Log.w("Citusmail", "embedding model not found: ${e.javaClass.simpleName}")
        null
    }
}
