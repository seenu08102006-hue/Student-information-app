package com.studentpulse.studentpulse

import android.content.Intent
import android.app.Activity
import android.provider.OpenableColumns
import android.provider.CalendarContract
import java.io.ByteArrayOutputStream
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var fileResult: MethodChannel.Result? = null
    private var saveBytes: ByteArray? = null
    private val fileLimit = 2 * 1024 * 1024

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "studentsphere/share")
            .setMethodCallHandler { call, result ->
                if (call.method != "share") {
                    result.notImplemented()
                } else {
                    val text = call.arguments as? String
                    if (text.isNullOrBlank()) {
                        result.error("INVALID_TEXT", "No link to share", null)
                    } else {
                        try {
                            val intent = Intent(Intent.ACTION_SEND).apply {
                                type = "text/plain"
                                putExtra(Intent.EXTRA_TEXT, text)
                            }
                            startActivity(Intent.createChooser(intent, null))
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("SHARE_UNAVAILABLE", "Share unavailable", null)
                        }
                    }
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "studentsphere/calendar")
            .setMethodCallHandler { call, result ->
                if (call.method != "insert") {
                    result.notImplemented()
                } else {
                    try {
                        val title = call.argument<String>("title")
                        val start = call.argument<Number>("start")?.toLong()
                        val deadline = call.argument<Boolean>("deadline") ?: false
                        require(!title.isNullOrBlank() && title.length <= 220 && start != null && start > 0)
                        val intent = Intent(Intent.ACTION_INSERT).apply {
                            data = CalendarContract.Events.CONTENT_URI
                            putExtra(CalendarContract.Events.TITLE, if (deadline) "Deadline: $title" else title)
                            putExtra(CalendarContract.EXTRA_EVENT_BEGIN_TIME, start)
                            putExtra(CalendarContract.EXTRA_EVENT_END_TIME, start + 30 * 60 * 1000L)
                        }
                        startActivity(intent)
                        result.success(null)
                    } catch (_: Exception) {
                        result.error("CALENDAR_UNAVAILABLE", "No calendar application available", null)
                    }
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "studentsphere/goal_files")
            .setMethodCallHandler { call, result ->
                if (fileResult != null) {
                    result.error("BUSY", "File selection already open", null)
                } else {
                    try {
                        when (call.method) {
                            "pick" -> {
                                fileResult = result
                                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                    addCategory(Intent.CATEGORY_OPENABLE)
                                    type = "*/*"
                                    putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("application/pdf", "image/png", "image/jpeg"))
                                }
                                startActivityForResult(intent, 4101)
                            }
                            "save" -> {
                                val bytes = call.argument<ByteArray>("bytes")
                                val name = call.argument<String>("name")
                                val mime = call.argument<String>("mime")
                                require(bytes != null && bytes.size <= fileLimit && !name.isNullOrBlank() &&
                                    mime in listOf("application/pdf", "image/png", "image/jpeg"))
                                saveBytes = bytes
                                fileResult = result
                                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                                    addCategory(Intent.CATEGORY_OPENABLE)
                                    type = mime
                                    putExtra(Intent.EXTRA_TITLE, name)
                                }
                                startActivityForResult(intent, 4102)
                            }
                            else -> result.notImplemented()
                        }
                    } catch (_: Exception) {
                        fileResult = null
                        saveBytes = null
                        result.error("FILE_UNAVAILABLE", "Could not access file", null)
                    }
                }
            }
    }

    @Deprecated("Activity result is provided by FlutterActivity")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != 4101 && requestCode != 4102) return
        val reply = fileResult ?: return
        fileResult = null
        val bytes = saveBytes
        saveBytes = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            reply.success(null)
            return
        }
        // File I/O may be slow for a cloud document; never block the UI thread.
        Thread {
            try {
                if (requestCode == 4102) {
                    require(bytes != null)
                    contentResolver.openOutputStream(uri, "w")!!.use { it.write(bytes) }
                    runOnUiThread { reply.success(true) }
                } else {
                    val mime = contentResolver.getType(uri)
                    require(mime in listOf("application/pdf", "image/png", "image/jpeg"))
                    var name = "attachment"
                    contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                        if (it.moveToFirst()) name = it.getString(0) ?: name
                    }
                    val output = ByteArrayOutputStream()
                    contentResolver.openInputStream(uri)!!.use { input ->
                        val buffer = ByteArray(8192)
                        while (true) {
                            val count = input.read(buffer)
                            if (count < 0) break
                            require(output.size() + count <= fileLimit)
                            output.write(buffer, 0, count)
                        }
                    }
                    val picked = mapOf("name" to name.take(150), "mime" to mime, "bytes" to output.toByteArray())
                    runOnUiThread { reply.success(picked) }
                }
            } catch (_: Exception) {
                runOnUiThread { reply.error("INVALID_FILE", "Only PDF, PNG or JPEG files up to 2 MB are supported", null) }
            }
        }.start()
    }
}
