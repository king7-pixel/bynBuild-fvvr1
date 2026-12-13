package com.example.bashar_downloader

import android.app.Activity
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.InputStream

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.bashar.downloader/native"
    private val REQUEST_CODE_WA_TREE = 9901
    private var sharedText: String? = null
    private var methodChannel: MethodChannel? = null
    private var pendingSafResult: MethodChannel.Result? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIntent(intent)
        sharedText?.let { text ->
            methodChannel?.invokeMethod("onSharedText", text)
            sharedText = null
        }
    }

    private fun handleIntent(intent: Intent?) {
        if (intent?.action == Intent.ACTION_SEND && intent.type == "text/plain") {
            sharedText = intent.getStringExtra(Intent.EXTRA_TEXT)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialSharedText" -> {
                    result.success(sharedText)
                    sharedText = null
                }
                "saveVideoToGallery" -> {
                    val filePath = call.argument<String>("filePath")
                    val fileName = call.argument<String>("fileName") ?: "BASHAR_${System.currentTimeMillis()}.mp4"
                    if (filePath != null) {
                        val saved = saveFileToMediaStore(FileInputStream(File(filePath)), fileName, true)
                        result.success(saved)
                    } else {
                        result.success(false)
                    }
                }
                "requestWhatsAppAccess" -> {
                    pendingSafResult = result
                    openWhatsAppTreePicker()
                }
                "getWhatsAppStatuses" -> {
                    result.success(fetchWhatsAppStatuses())
                }
                "saveWhatsAppStatus" -> {
                    val uriStr = call.argument<String>("uri") ?: ""
                    val name = call.argument<String>("name") ?: "BASHAR_WA_${System.currentTimeMillis()}"
                    val isVideo = call.argument<Boolean>("isVideo") ?: false
                    val isSaf = call.argument<Boolean>("isSaf") ?: false
                    val saved = saveStatusItem(uriStr, name, isVideo, isSaf)
                    result.success(saved)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun openWhatsAppTreePicker() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                val initialUri = Uri.parse("content://com.android.externalstorage.documents/document/primary%3AAndroid%2Fmedia%2Fcom.whatsapp%2FWhatsApp%2FMedia%2F.Statuses")
                putExtra(DocumentsContract.EXTRA_INITIAL_URI, initialUri)
            }
            startActivityForResult(intent, REQUEST_CODE_WA_TREE)
        } else {
            pendingSafResult?.success(true)
            pendingSafResult = null
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQUEST_CODE_WA_TREE) {
            if (resultCode == Activity.RESULT_OK && data?.data != null) {
                val treeUri = data.data!!
                contentResolver.takePersistableUriPermission(
                    treeUri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION
                )
                getSharedPreferences("bashar_prefs", Context.MODE_PRIVATE)
                    .edit()
                    .putString("wa_tree_uri", treeUri.toString())
                    .apply()
                pendingSafResult?.success(true)
            } else {
                pendingSafResult?.success(false)
            }
            pendingSafResult = null
        }
    }

    private fun fetchWhatsAppStatuses(): Map<String, Any> {
        val items = mutableListOf<Map<String, Any>>()

        val legacyPaths = listOf(
            File(Environment.getExternalStorageDirectory(), "WhatsApp/Media/.Statuses"),
            File(Environment.getExternalStorageDirectory(), "Android/media/com.whatsapp/WhatsApp/Media/.Statuses"),
            File(Environment.getExternalStorageDirectory(), "WhatsApp Business/Media/.Statuses"),
            File(Environment.getExternalStorageDirectory(), "Android/media/com.whatsapp.w4b/WhatsApp Business/Media/.Statuses")
        )

        for (dir in legacyPaths) {
            if (dir.exists() && dir.canRead()) {
                val files = dir.listFiles()
                if (files != null && files.isNotEmpty()) {
                    for (f in files) {
                        val fileName: String = f.name
                        val lowerName: String = fileName.lowercase()
                        if (lowerName.endsWith(".mp4") || lowerName.endsWith(".jpg") || lowerName.endsWith(".jpeg") || lowerName.endsWith(".png")) {
                            items.add(
                                mapOf(
                                    "uri" to f.absolutePath,
                                    "name" to fileName,
                                    "isVideo" to lowerName.endsWith(".mp4"),
                                    "isSaf" to false
                                )
                            )
                        }
                    }
                    return mapOf("hasPermission" to true, "items" to items)
                }
            }
        }

        val savedUriStr = getSharedPreferences("bashar_prefs", Context.MODE_PRIVATE).getString("wa_tree_uri", null)
        if (savedUriStr != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
            try {
                val treeUri = Uri.parse(savedUriStr)
                val docId = DocumentsContract.getTreeDocumentId(treeUri)
                val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, docId)
                contentResolver.query(
                    childrenUri,
                    arrayOf(
                        DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                        DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                        DocumentsContract.Document.COLUMN_MIME_TYPE
                    ),
                    null,
                    null,
                    null
                )?.use { cursor ->
                    val idIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
                    val nameIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                    while (cursor.moveToNext()) {
                        val docItemId = if (idIdx >= 0) cursor.getString(idIdx) else null
                        val displayName = if (nameIdx >= 0) cursor.getString(nameIdx) else null
                        if (docItemId != null && displayName != null) {
                            val lowerName: String = displayName.lowercase()
                            if (lowerName.endsWith(".mp4") || lowerName.endsWith(".jpg") || lowerName.endsWith(".jpeg") || lowerName.endsWith(".png")) {
                                val itemUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docItemId)
                                items.add(
                                    mapOf(
                                        "uri" to itemUri.toString(),
                                        "name" to displayName,
                                        "isVideo" to lowerName.endsWith(".mp4"),
                                        "isSaf" to true
                                    )
                                )
                            }
                        }
                    }
                }
                return mapOf("hasPermission" to true, "items" to items)
            } catch (_: Exception) {}
        }

        return mapOf("hasPermission" to (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q), "items" to items)
    }

    private fun saveStatusItem(uriOrPath: String, name: String, isVideo: Boolean, isSaf: Boolean): Boolean {
        return try {
            val inputStream: InputStream? = if (isSaf) {
                contentResolver.openInputStream(Uri.parse(uriOrPath))
            } else {
                FileInputStream(File(uriOrPath))
            }
            if (inputStream == null) return false
            val prefixName = "BASHAR_WA_${System.currentTimeMillis()}_$name"
            saveFileToMediaStore(inputStream, prefixName, isVideo)
        } catch (_: Exception) {
            false
        }
    }

    private fun saveFileToMediaStore(inputStream: InputStream, fileName: String, isVideo: Boolean): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val collection = if (isVideo) {
                    MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                } else {
                    MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                }
                val relPath = if (isVideo) {
                    Environment.DIRECTORY_MOVIES + "/BASHAR"
                } else {
                    Environment.DIRECTORY_PICTURES + "/BASHAR"
                }
                val mimeType = if (isVideo) "video/mp4" else "image/jpeg"

                val values = ContentValues().apply {
                    put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                    put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
                    put(MediaStore.MediaColumns.RELATIVE_PATH, relPath)
                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                }

                val resolver = contentResolver
                val uri = resolver.insert(collection, values) ?: return false

                resolver.openOutputStream(uri)?.use { out ->
                    inputStream.use { input ->
                        input.copyTo(out)
                    }
                }

                values.clear()
                values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
                true
            } else {
                val baseDir = if (isVideo) {
                    Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MOVIES)
                } else {
                    Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES)
                }
                val targetDir = File(baseDir, "BASHAR")
                if (!targetDir.exists()) targetDir.mkdirs()
                val destFile = File(targetDir, fileName)
                destFile.outputStream().use { out ->
                    inputStream.use { input ->
                        input.copyTo(out)
                    }
                }
                MediaScannerConnection.scanFile(
                    this,
                    arrayOf(destFile.absolutePath),
                    arrayOf(if (isVideo) "video/mp4" else "image/jpeg"),
                    null
                )
                true
            }
        } catch (_: Exception) {
            false
        }
    }
}
