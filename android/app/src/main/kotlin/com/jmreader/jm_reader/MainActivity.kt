package com.jmreader.jm_reader

import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.content.pm.Signature
import android.media.MediaScannerConnection
import android.net.ConnectivityManager
import android.net.Uri
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.Settings
import android.util.Log
import android.view.KeyEvent
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.TextRecognizer
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
import com.google.mlkit.vision.text.japanese.JapaneseTextRecognizerOptions
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.tom_roush.pdfbox.io.MemoryUsageSetting
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.pdmodel.encryption.AccessPermission
import com.tom_roush.pdfbox.pdmodel.encryption.StandardProtectionPolicy
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * 主 Activity：
 * 1. 阅读器开启音量键翻页时，拦截音量键并转发给 Flutter
 * 2. 提供下载前台服务的启停通道，保证后台下载不被系统回收
 */
class MainActivity : FlutterActivity() {

    private val channelName = "jm_reader/platform"
    private var methodChannel: MethodChannel? = null
    private var updateVerificationPending = false
    private var verifiedUpdateApk: CachedUpdateApk? = null
    private var pendingUpdateSave: UpdateSaveRequest? = null

    private data class CachedUpdateApk(val file: File, val size: Long, val modified: Long) {
        fun isUnchanged(): Boolean =
            file.isFile && file.length() == size && file.lastModified() == modified
    }

    private data class UpdateSaveRequest(
        val apk: CachedUpdateApk,
        val result: MethodChannel.Result,
        var copying: Boolean = false,
    )

    /** 仅在阅读器页面开启，避免影响系统音量调节 */
    private var volumeKeyEnabled = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        methodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "setVolumeKeyEnabled" -> {
                    volumeKeyEnabled = call.arguments as? Boolean ?: false
                    result.success(true)
                }

                "startForeground" -> {
                    val title = call.argument<String>("title") ?: "EAX管理器"
                    val text = call.argument<String>("text") ?: "正在下载"
                    val intent = Intent(this, DownloadForegroundService::class.java).apply {
                        putExtra("title", title)
                        putExtra("text", text)
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        startForegroundService(intent)
                    } else {
                        startService(intent)
                    }
                    result.success(true)
                }

                "stopForeground" -> {
                    stopService(Intent(this, DownloadForegroundService::class.java))
                    result.success(true)
                }

                "hasAllFilesAccess" -> result.success(hasAllFilesAccess())

                "requestAllFilesAccess" -> {
                    requestAllFilesAccess()
                    result.success(true)
                }

                "isVpnActive" -> result.success(isVpnActive())

                "systemProxy" -> result.success(systemProxy())

                "scanMedia" -> {
                    scanMedia(call.argument<List<String>>("paths") ?: emptyList())
                    result.success(true)
                }

                "openUrl" -> {
                    result.success(openUrl(call.argument<String>("url") ?: ""))
                }

                "shareFile" -> {
                    result.success(
                        shareFile(
                            call.argument<String>("path") ?: "",
                            call.argument<String>("mimeType")
                                ?: "application/octet-stream",
                            call.argument<String>("title") ?: "分享",
                        ),
                    )
                }

                "verifyUpdateApk" -> {
                    val args = call.arguments as? Map<*, *>
                    verifyUpdateApk(
                        args?.get("path") as? String ?: "",
                        args?.get("version") as? String ?: "",
                        result,
                    )
                }

                "saveUpdateApk" -> {
                    val args = call.arguments as? Map<*, *>
                    saveUpdateApk(args?.get("path") as? String ?: "", result)
                }

                "protectPdf" -> {
                    val input = call.argument<String>("input") ?: ""
                    val output = call.argument<String>("output") ?: ""
                    val password = call.argument<String>("password") ?: ""
                    Thread {
                        val ok = protectPdf(input, output, password)
                        runOnUiThread { result.success(ok) }
                    }.start()
                }

                "recognizeImageText" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    if (bytes == null || bytes.isEmpty()) {
                        result.success(emptyList<String>())
                    } else {
                        recognizeImageText(bytes, result)
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    /**
     * 系统里是否有一条 VPN 连接在跑。
     *
     * 「绕过 DNS 污染」自动模式靠它判断：挂了 VPN 就不要再自己指定 IP，
     * 否则 VPN 的分流规则会因为拿不到域名而认错目标。
     */
    private fun isVpnActive(): Boolean {
        val manager = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: return false
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return false
        return try {
            manager.allNetworks.any { network ->
                val caps = manager.getNetworkCapabilities(network) ?: return@any false
                caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
            }
        } catch (e: Exception) {
            false
        }
    }

    /**
     * 系统全局 HTTP 代理，形如 "127.0.0.1:7890"；没设置返回 null。
     *
     * Dart 的网络库不读系统代理，所以这种模式的梯子对 App 是隐形的，
     * 需要主动检测出来提示用户手填到设置里。
     */
    private fun systemProxy(): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return null
        val manager = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: return null
        return try {
            val proxy = manager.defaultProxy ?: return null
            val host = proxy.host ?: return null
            if (host.isEmpty() || proxy.port <= 0) null else "$host:${proxy.port}"
        } catch (e: Exception) {
            null
        }
    }

    /**
     * 让系统相册重新看一眼这些目录。
     *
     * 目录里放了 .nomedia 之后，相册就不会再收录里面的图片。
     *
     * 这里只做「通知扫描」，绝对不能顺手去删媒体库里的记录：部分 ROM 上
     * 按 _data 删 MediaStore 记录会连真实文件一起删掉，用户下载好的本子
     * 会整批消失，只剩一个空目录。相册里以前留下的条目让系统自己刷新就好，
     * 丢几个缩略图是小事，丢用户的下载是大事。
     */
    private fun scanMedia(paths: List<String>) {
        if (paths.isEmpty()) return
        // 目录和目录里的 .nomedia 都交给扫描器：有的 ROM 只认文件路径
        val targets = mutableListOf<String>()
        for (path in paths) {
            targets.add(path)
            targets.add("$path/$NOMEDIA_FILE")
        }
        try {
            MediaScannerConnection.scanFile(this, targets.toTypedArray(), null) { _, _ -> }
        } catch (e: Exception) {
            // 扫描失败不影响 App 使用
        }
    }

    private fun cachedUpdateApk(path: String): CachedUpdateApk? {
        if (path.isEmpty()) return null
        return try {
            val file = File(path).canonicalFile
            val parent = file.parentFile ?: return null
            if (parent.parentFile != cacheDir.canonicalFile ||
                !parent.name.startsWith(UPDATE_CACHE_PREFIX) ||
                !file.name.endsWith(".apk") ||
                !file.isFile
            ) return null
            val length = file.length()
            if (length <= 0L) return null
            CachedUpdateApk(file, length, file.lastModified())
        } catch (_: Exception) {
            null
        }
    }

    private fun verifyUpdateApk(path: String, version: String, result: MethodChannel.Result) {
        if (updateVerificationPending || pendingUpdateSave != null) {
            result.success(false)
            return
        }
        verifiedUpdateApk = null
        if (version.isBlank()) {
            result.success(false)
            return
        }

        updateVerificationPending = true
        Thread {
            val verified = try {
                cachedUpdateApk(path)?.takeIf {
                    matchesInstalledPackage(it.file, version) && it.isUnchanged()
                }
            } catch (_: Exception) {
                null
            }
            runOnUiThread {
                updateVerificationPending = false
                verifiedUpdateApk = verified
                result.success(verified != null)
            }
        }.start()
    }

    @Suppress("DEPRECATION")
    private fun matchesInstalledPackage(file: File, version: String): Boolean {
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            PackageManager.GET_SIGNING_CERTIFICATES
        } else {
            PackageManager.GET_SIGNATURES
        }
        val installed = packageManager.getPackageInfo(packageName, flags)
        val archive = packageManager.getPackageArchiveInfo(file.path, flags) ?: return false
        if (archive.packageName != packageName ||
            archive.versionName != version ||
            PackageInfoCompat.getLongVersionCode(archive) <= PackageInfoCompat.getLongVersionCode(installed)
        ) return false

        val signers = apkSigners(installed)
        return signers.isNotEmpty() && signers == apkSigners(archive)
    }

    @Suppress("DEPRECATION")
    private fun apkSigners(info: PackageInfo): Set<Signature> = (
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.signingInfo?.apkContentsSigners
        } else {
            info.signatures
        }
    )?.toSet().orEmpty()

    @Suppress("DEPRECATION")
    private fun saveUpdateApk(path: String, result: MethodChannel.Result) {
        if (updateVerificationPending || pendingUpdateSave != null) {
            result.error("update_apk_busy", "已有安装包正在校验或保存", null)
            return
        }
        val apk = cachedUpdateApk(path)
        if (apk == null || apk != verifiedUpdateApk) {
            result.error("update_apk_unverified", "安装包尚未通过校验或文件已变化", null)
            return
        }
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "application/vnd.android.package-archive"
            putExtra(Intent.EXTRA_LOCAL_ONLY, true)
            putExtra(Intent.EXTRA_TITLE, apk.file.name)
        }
        pendingUpdateSave = UpdateSaveRequest(apk, result)
        try {
            startActivityForResult(intent, REQUEST_SAVE_UPDATE_APK)
        } catch (_: Exception) {
            pendingUpdateSave = null
            result.error("update_apk_save_failed", "无法打开系统文件保存窗口", null)
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_SAVE_UPDATE_APK) return
        val request = pendingUpdateSave ?: return
        if (request.copying) return

        if (resultCode == RESULT_CANCELED) {
            pendingUpdateSave = null
            request.result.success(false)
            return
        }
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null || uri.scheme != ContentResolver.SCHEME_CONTENT) {
            pendingUpdateSave = null
            request.result.error("update_apk_save_failed", "系统未返回可写入的文件位置", null)
            return
        }

        request.copying = true
        Thread {
            val saved = copyUpdateApk(request.apk, uri)
            runOnUiThread {
                pendingUpdateSave = null
                if (saved) {
                    verifiedUpdateApk = null
                    request.result.success(true)
                } else {
                    request.result.error("update_apk_save_failed", "无法完整保存安装包", null)
                }
            }
        }.start()
    }

    private fun copyUpdateApk(apk: CachedUpdateApk, uri: Uri): Boolean {
        val saved = try {
            apk.isUnchanged() && apk.file.inputStream().use { input ->
                val output = contentResolver.openOutputStream(uri, "w") ?: return@use false
                output.use { input.copyTo(it) == apk.size } && apk.isUnchanged()
            }
        } catch (_: Exception) {
            false
        }
        if (!saved) {
            // 系统的创建文档操作会新建文件，写入失败时清理此不完整副本。
            runCatching {
                if (DocumentsContract.isDocumentUri(this, uri)) {
                    DocumentsContract.deleteDocument(contentResolver, uri)
                }
            }
        }
        return saved
    }

    /** 用系统浏览器打开链接（下载页、新版本安装包） */
    private fun openUrl(url: String): Boolean {
        if (url.isEmpty()) return false
        return try {
            startActivity(
                Intent(Intent.ACTION_VIEW, Uri.parse(url))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
            true
        } catch (e: Exception) {
            // 没有浏览器或链接不合法
            false
        }
    }

    /**
     * 系统分享面板：用 FileProvider 把文件临时授权给 QQ、微信等。
     *
     * 长期保存的 PDF 在下载目录里，不在 FileProvider 的 cache-path 下。
     * 遇到这种路径时复制一份到 cache/share 再分享，原文件仍保留在下载目录。
     */
    private fun shareFile(path: String, mimeType: String, title: String): Boolean {
        if (path.isEmpty()) return false
        val source = File(path)
        if (!source.exists() || source.length() <= 0L) return false
        return try {
            val file = fileForSharing(source)
            val uri = FileProvider.getUriForFile(
                this,
                "$packageName.fileprovider",
                file,
            )
            val send = Intent(Intent.ACTION_SEND).apply {
                type = mimeType.ifEmpty { "application/octet-stream" }
                putExtra(Intent.EXTRA_STREAM, uri)
                putExtra(Intent.EXTRA_SUBJECT, title)
                clipData = android.content.ClipData.newRawUri(title, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            val chooser = Intent.createChooser(send, title.ifEmpty { "分享" }).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(chooser)
            true
        } catch (e: Exception) {
            Log.e("EAXShare", "shareFile failed: $path", e)
            false
        }
    }

    private fun fileForSharing(source: File): File {
        val providerRoot = File(cacheDir, "share").apply { mkdirs() }
        val direct = try {
            FileProvider.getUriForFile(this, "$packageName.fileprovider", source)
            source
        } catch (_: IllegalArgumentException) {
            null
        }
        if (direct != null) return direct

        val pathKey = Integer.toHexString(source.absolutePath.hashCode())
        val shareDir = File(providerRoot, pathKey).apply { mkdirs() }
        val safeName = source.name
            .replace(Regex("[\\\\/:*?\"<>|\\r\\n\\t]"), "_")
            .ifBlank { "EAX分享.pdf" }
        val target = File(shareDir, safeName)
        if (target.exists() &&
            target.length() == source.length() &&
            target.lastModified() == source.lastModified()
        ) {
            return target
        }

        source.copyTo(target, overwrite = true)
        target.setLastModified(source.lastModified())
        return target
    }

    /**
     * 给 PDF 加打开密码。PDFBox 在原生层跑，几百页也不会卡住界面。
     */
    private fun protectPdf(input: String, output: String, password: String): Boolean {
        if (input.isEmpty() || output.isEmpty() || password.isEmpty()) return false
        var document: PDDocument? = null
        return try {
            PDFBoxResourceLoader.init(applicationContext)
            document = PDDocument.load(
                File(input),
                MemoryUsageSetting.setupTempFileOnly().setTempDir(cacheDir),
            )
            val permission = AccessPermission()
            val policy = StandardProtectionPolicy(password, password, permission)
            policy.encryptionKeyLength = 256
            document.protect(policy)
            document.save(output)
            true
        } catch (e: Exception) {
            File(output).delete()
            false
        } finally {
            try {
                document?.close()
            } catch (e: Exception) {
                // 关闭失败不影响已经写出的文件
            }
        }
    }

    /** 两套文字模型仅在本机处理缩放后的图片。 */
    private fun recognizeImageText(bytes: ByteArray, result: MethodChannel.Result) {
        Thread {
            val recognizers = mutableListOf<TextRecognizer>()
            try {
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
                require(bounds.outWidth in 1..1600 && bounds.outHeight in 1..1600)
                val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                    ?: throw IllegalArgumentException("无法解码图片")
                try {
                    val image = InputImage.fromBitmap(bitmap, 0)
                    recognizers += TextRecognition.getClient(JapaneseTextRecognizerOptions.Builder().build())
                    recognizers += TextRecognition.getClient(ChineseTextRecognizerOptions.Builder().build())
                    val tasks = recognizers.map { it.process(image) }
                    Tasks.await(Tasks.whenAllComplete(tasks))
                    tasks.forEachIndexed { index, task ->
                        if (!task.isSuccessful) {
                            val script = if (index == 0) "Japanese" else "Chinese"
                            Log.w("EaxImageOcr", "$script text recognition failed", task.exception)
                        }
                    }
                    if (tasks.none { it.isSuccessful }) {
                        throw IllegalStateException("文字识别没有返回结果", tasks.firstOrNull()?.exception)
                    }
                    val lines = tasks.filter { it.isSuccessful }
                        .flatMap { it.result.textBlocks }
                        .flatMap { it.lines }
                        .map { it.text.trim() }
                        .filter { it.isNotEmpty() }
                        .distinct()
                        .take(MAX_OCR_LINES)
                    runOnUiThread { result.success(lines) }
                } finally {
                    bitmap.recycle()
                }
            } catch (e: Exception) {
                Log.w("EaxImageOcr", "On-device text recognition failed", e)
                runOnUiThread { result.error("ocr_failed", "本机文字识别失败", null) }
            } finally {
                recognizers.forEach { it.close() }
            }
        }.start()
    }

    /** 是否已拿到公共目录的写权限 */
    private fun hasAllFilesAccess(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Environment.isExternalStorageManager()
        } else {
            checkSelfPermission(android.Manifest.permission.WRITE_EXTERNAL_STORAGE) ==
                PackageManager.PERMISSION_GRANTED
        }
    }

    /** 申请「所有文件访问」：系统设置页授权后返回本应用 */
    private fun requestAllFilesAccess() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            if (Environment.isExternalStorageManager()) return
            val intent = Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION).apply {
                data = Uri.parse("package:$packageName")
            }
            try {
                startActivity(intent)
            } catch (e: Exception) {
                // 部分定制 ROM 没有应用级入口，退回总入口
                startActivity(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
            }
        } else {
            requestPermissions(
                arrayOf(android.Manifest.permission.WRITE_EXTERNAL_STORAGE),
                REQUEST_STORAGE_CODE,
            )
        }
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (volumeKeyEnabled) {
            when (event.keyCode) {
                KeyEvent.KEYCODE_VOLUME_UP, KeyEvent.KEYCODE_VOLUME_DOWN -> {
                    if (event.action == KeyEvent.ACTION_DOWN) {
                        val delta = if (event.keyCode == KeyEvent.KEYCODE_VOLUME_UP) 1 else -1
                        methodChannel?.invokeMethod("onVolumeKey", delta)
                    }
                    // delta: +1 = 音量上键（往上翻），-1 = 音量下键（往下翻）
                    // 上下都吞掉，避免同时改变系统音量
                    return true
                }
            }
        }
        return super.dispatchKeyEvent(event)
    }

    companion object {
        private const val REQUEST_STORAGE_CODE = 1001
        private const val REQUEST_SAVE_UPDATE_APK = 7241
        private const val UPDATE_CACHE_PREFIX = "eax-update-"

        /** 与 Dart 侧 JmStorage.nomediaFileName 保持一致 */
        private const val NOMEDIA_FILE = ".nomedia"

        /** 封面 OCR 最多返回多少行 */
        private const val MAX_OCR_LINES = 24
    }
}
