package com.soundlounge.soundlounge

import android.content.ActivityNotFoundException
import android.content.Intent
import androidx.core.content.FileProvider
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : AudioServiceActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "soundlounge/update").setMethodCallHandler { call, result ->
            if (call.method != "install") return@setMethodCallHandler result.notImplemented()
            try {
                // The provider hands out nothing but the folder of the update, see res/xml/update_paths.xml.
                val file = FileProvider.getUriForFile(this, "$packageName.update", File(call.arguments as String))
                startActivity(
                    Intent(Intent.ACTION_VIEW)
                        .setDataAndType(file, "application/vnd.android.package-archive")
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                )
                result.success(null)
            } catch (e: ActivityNotFoundException) {
                result.error("none", "nothing installs apps here", null)
            } catch (e: IllegalArgumentException) {
                result.error("place", "not the folder of the update", null)
            }
        }
    }
}
