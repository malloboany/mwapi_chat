package dev.mwapi.client.mwapi_chat

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.pdf.PdfDocument
import android.graphics.pdf.PdfRenderer
import android.text.Layout
import android.text.StaticLayout
import android.text.TextDirectionHeuristics
import android.text.TextPaint
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.provider.Settings
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.Locale

class MainActivity : FlutterActivity() {
    private lateinit var voice: MethodChannel
    private var workspaceBridge: WorkspaceBridge? = null
    private var firebaseBridge: FirebaseBridge? = null
    private var recognition: SpeechRecognizer? = null
    private var activeListen: Int? = null
    private var permissionRequest: ListenRequest? = null
    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private var ttsGeneration = 0
    private var speaking: SpeakRequest? = null
    private var utteranceId = 0

    private data class ListenRequest(val id: Int, val language: String, val result: MethodChannel.Result)
    private data class SpeakRequest(val id: String, val text: String, val language: String, val result: MethodChannel.Result)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        workspaceBridge = WorkspaceBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        firebaseBridge = FirebaseBridge(this, flutterEngine.dartExecutor.binaryMessenger).also { it.register() }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mwapi/app").setMethodCallHandler { call, result ->
            if (call.method != "version") {
                result.notImplemented()
            } else {
                @Suppress("DEPRECATION")
                val info = packageManager.getPackageInfo(packageName, 0)
                val build = if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
                result.success("${info.versionName} ($build)")
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mwapi/files").setMethodCallHandler { call, result ->
            when (call.method) {
                "extractPdfText" -> {
                    val bytes = call.arguments as? ByteArray
                    if (Build.VERSION.SDK_INT < 35 || bytes == null || bytes.size > 10 * 1024 * 1024) {
                        result.success(null)
                    } else Thread {
                        val text = extractPdfText(bytes)
                        runOnUiThread { result.success(text) }
                    }.start()
                }
                "renderOcrPages" -> {
                    val bytes = call.arguments as? ByteArray
                    if (bytes == null || bytes.size > 10 * 1024 * 1024) result.success(null)
                    else Thread {
                        val pages = renderOcrPages(bytes)
                        runOnUiThread { result.success(pages) }
                    }.start()
                }
                "generatePdf" -> {
                    val blocks = (call.arguments as? List<*>)?.mapNotNull { item ->
                        val map = item as? Map<*, *> ?: return@mapNotNull null
                        val text = map["text"] as? String ?: return@mapNotNull null
                        Pair(text, map["heading"] == true)
                    }
                    if (blocks.isNullOrEmpty() || blocks.sumOf { it.first.length } > 160000) {
                        result.error("pdf", "Invalid document content.", null)
                    } else Thread {
                        val bytes = generatePdf(blocks)
                        runOnUiThread {
                            if (bytes == null) result.error("pdf", "PDF generation failed or exceeded its limits.", null)
                            else result.success(bytes)
                        }
                    }.start()
                }
                else -> result.notImplemented()
            }
        }
        voice = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mwapi/voice")
        voice.setMethodCallHandler { call, result ->
            when (call.method) {
                "listen" -> {
                    val id = call.argument<Int>("id")
                    val language = call.argument<String>("language") ?: "ar-SY"
                    if (id == null) result.error("voice", "voice.invalidVoiceRequest", null)
                    else listen(ListenRequest(id, language, result))
                }
                "stopListening" -> { recognition?.stopListening(); result.success(null) }
                "cancelListening" -> { cancelListening(); result.success(null) }
                "speak" -> speak(call.argument<String>("text") ?: "", call.argument<String>("language") ?: "ar", result)
                "stopSpeaking" -> { stopSpeaking(); result.success(null) }
                "openTtsSettings" -> result.success(openTtsSetup(false))
                "installTtsData" -> result.success(openTtsSetup(true))
                else -> result.notImplemented()
            }
        }
    }

    private fun generatePdf(blocks: List<Pair<String, Boolean>>): ByteArray? {
        val width = 595
        val height = 842
        val margin = 42f
        val bottom = height - margin
        val document = PdfDocument()
        var pageNumber = 0
        var page = document.startPage(PdfDocument.PageInfo.Builder(width, height, ++pageNumber).create())
        var y = margin
        fun nextPage() {
            document.finishPage(page)
            if (pageNumber >= 40) throw IllegalArgumentException("Page limit")
            page = document.startPage(PdfDocument.PageInfo.Builder(width, height, ++pageNumber).create())
            y = margin
        }
        return try {
            for ((text, heading) in blocks) {
                if (text.isEmpty()) { y += 9; continue }
                val paint = TextPaint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply {
                    color = if (heading) Color.rgb(15, 118, 110) else Color.rgb(15, 23, 42)
                    textSize = if (heading) 19f else 12f
                    typeface = Typeface.create("sans-serif", if (heading) Typeface.BOLD else Typeface.NORMAL)
                }
                val layout = StaticLayout.Builder.obtain(text, 0, text.length, paint, (width - 2 * margin).toInt())
                    .setAlignment(Layout.Alignment.ALIGN_NORMAL)
                    .setTextDirection(TextDirectionHeuristics.FIRSTSTRONG_LTR)
                    .setIncludePad(false)
                    .setLineSpacing(3f, 1f)
                    .build()
                var first = 0
                while (first < layout.lineCount) {
                    val firstTop = layout.getLineTop(first)
                    var last = first
                    while (last < layout.lineCount && y + layout.getLineBottom(last) - firstTop <= bottom) last++
                    if (last == first) { nextPage(); continue }
                    val segmentHeight = layout.getLineBottom(last - 1) - firstTop
                    val canvas = page.canvas
                    canvas.save()
                    canvas.clipRect(margin, y, width - margin, y + segmentHeight)
                    canvas.translate(margin, y - firstTop)
                    layout.draw(canvas)
                    canvas.restore()
                    y += segmentHeight
                    first = last
                    if (first < layout.lineCount) nextPage()
                }
                y += if (heading) 10f else 8f
            }
            document.finishPage(page)
            ByteArrayOutputStream().use { out ->
                document.writeTo(out)
                out.toByteArray().takeIf { it.size <= 5 * 1024 * 1024 }
            }
        } catch (_: Exception) { null }
        finally { try { document.close() } catch (_: Exception) {} }
    }

    private fun renderOcrPages(bytes: ByteArray): Map<String, Any>? {
        val file = try { File.createTempFile("mwapi-ocr-", ".pdf", cacheDir) } catch (_: Exception) { return null }
        return try {
            file.writeBytes(bytes)
            ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY).use { descriptor ->
                PdfRenderer(descriptor).use { renderer ->
                    val pages = mutableListOf<ByteArray>()
                    for (index in 0 until minOf(renderer.pageCount, 6)) {
                        renderer.openPage(index).use { page ->
                            val scale = 1700f / maxOf(page.width, page.height)
                            val bitmap = Bitmap.createBitmap(
                                maxOf(1, (page.width * scale).toInt()),
                                maxOf(1, (page.height * scale).toInt()),
                                Bitmap.Config.ARGB_8888
                            )
                            try {
                                bitmap.eraseColor(Color.WHITE)
                                page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                                ByteArrayOutputStream().use { output ->
                                    if (!bitmap.compress(Bitmap.CompressFormat.JPEG, 88, output)) throw IllegalStateException("JPEG encoding failed")
                                    pages.add(output.toByteArray())
                                }
                            } finally { bitmap.recycle() }
                        }
                    }
                    mapOf("pages" to pages, "total" to renderer.pageCount)
                }
            }
        } catch (_: Exception) { null }
        finally { file.delete() }
    }

    private fun extractPdfText(bytes: ByteArray): Map<String, Any>? {
        if (Build.VERSION.SDK_INT < 35) return null
        val file = try { File.createTempFile("mwapi-pdf-", ".pdf", cacheDir) } catch (_: Exception) { return null }
        return try {
            file.writeBytes(bytes)
            ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY).use { descriptor ->
                PdfRenderer(descriptor).use { renderer ->
                    val pages = mutableListOf<String>()
                    var total = 0
                    for (index in 0 until minOf(renderer.pageCount, 300)) {
                        val text = renderer.openPage(index).use { page -> page.textContents.joinToString("\n") { it.text } }
                        total += text.length
                        if (total > 500000) break
                        pages.add(text)
                    }
                    mapOf("pages" to pages, "complete" to (pages.size == renderer.pageCount))
                }
            }
        } catch (_: Exception) { null }
        finally { file.delete() }
    }

    private fun listen(request: ListenRequest) {
        cancelListening()
        if (!SpeechRecognizer.isRecognitionAvailable(this)) {
            request.result.error("unavailable", "voice.speechRecognitionIsUnavailableOnThisDevice", null)
            return
        }
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            permissionRequest = request
            requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), 71)
        } else startRecognition(request)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        workspaceBridge?.onPermissionResult(requestCode, grantResults)
        firebaseBridge?.onPermissionResult(requestCode)
        if (requestCode != 71) return
        val request = permissionRequest ?: return
        permissionRequest = null
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) startRecognition(request)
        else request.result.error("permission", "voice.allowTheAppToUseTheMicrophone", null)
    }

    private fun startRecognition(request: ListenRequest) {
        try {
            val recognizer = SpeechRecognizer.createSpeechRecognizer(this)
            recognition = recognizer
            activeListen = request.id
            recognizer.setRecognitionListener(object : RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) {}
                override fun onBeginningOfSpeech() {}
                override fun onRmsChanged(rmsdB: Float) {}
                override fun onBufferReceived(buffer: ByteArray?) {}
                override fun onEndOfSpeech() {}
                override fun onEvent(eventType: Int, params: Bundle?) {}
                override fun onPartialResults(results: Bundle?) {
                    val text = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull() ?: return
                    if (activeListen == request.id) voice.invokeMethod("partial", mapOf("id" to request.id, "text" to text))
                }
                override fun onResults(results: Bundle?) {
                    if (activeListen != request.id) return
                    val text = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull().orEmpty()
                    finishListening()
                    voice.invokeMethod("final", mapOf("id" to request.id, "text" to text))
                }
                override fun onError(error: Int) {
                    if (activeListen != request.id) return
                    finishListening()
                    val message = when (error) {
                        SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "voice.noClearSpeechDetectedTryAgain"
                        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "voice.allowMicrophoneAccess"
                        SpeechRecognizer.ERROR_NETWORK, SpeechRecognizer.ERROR_NETWORK_TIMEOUT -> "voice.couldNotConnectToSpeechRecognition"
                        else -> "voice.couldNotRecogniseSpeechCheckLanguageAnd"
                    }
                    voice.invokeMethod("speechError", mapOf("id" to request.id, "message" to message))
                }
            })
            val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                putExtra(RecognizerIntent.EXTRA_LANGUAGE, request.language)
                putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
            }
            recognizer.startListening(intent)
            request.result.success(true)
        } catch (_: Exception) {
            finishListening()
            request.result.error("listen", "voice.couldNotStartTheMicrophone", null)
        }
    }

    private fun finishListening() {
        activeListen = null
        recognition?.destroy()
        recognition = null
    }

    private fun cancelListening() {
        permissionRequest?.result?.success(false)
        permissionRequest = null
        activeListen = null
        recognition?.cancel()
        finishListening()
    }

    private fun speak(text: String, language: String, result: MethodChannel.Result) {
        if (text.isBlank()) { result.success(true); return }
        stopSpeaking()
        val request = SpeakRequest((++utteranceId).toString(), text, language, result)
        speaking = request
        if (ttsReady) play(request)
        else if (tts == null) {
            val generation = ++ttsGeneration
            tts = TextToSpeech(this) { status ->
                Handler(Looper.getMainLooper()).post {
                    if (generation != ttsGeneration) return@post
                    if (status != TextToSpeech.SUCCESS) {
                        speaking?.result?.error("tts_unavailable", "voice.textToSpeechIsUnavailableOnThis", null)
                        speaking = null
                        releaseTts()
                    } else {
                        ttsReady = true
                        tts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                            override fun onStart(id: String?) {}
                            override fun onDone(id: String?) = runOnUiThread { finishSpeech(id, true) }
                            @Deprecated("Deprecated in Java")
                            override fun onError(id: String?) = runOnUiThread { failSpeech(id) }
                            override fun onError(id: String?, errorCode: Int) = runOnUiThread { failSpeech(id, errorCode) }
                            override fun onStop(id: String?, interrupted: Boolean) = runOnUiThread { finishSpeech(id, false) }
                        })
                        speaking?.let(::play)
                    }
                }
            }
        }
    }

    private fun play(request: SpeakRequest) {
        val engine = tts ?: return
        var status = engine.setLanguage(Locale.forLanguageTag(request.language))
        if (status < TextToSpeech.LANG_AVAILABLE && request.language == "ar") {
            val regional = engine.setLanguage(Locale.forLanguageTag("ar-SA"))
            if (regional >= TextToSpeech.LANG_AVAILABLE || regional == TextToSpeech.LANG_MISSING_DATA) status = regional
        }
        if (status < TextToSpeech.LANG_AVAILABLE) {
            languageError(request, status == TextToSpeech.LANG_MISSING_DATA)
            return
        }
        if (engine.speak(request.text, TextToSpeech.QUEUE_FLUSH, null, request.id) == TextToSpeech.ERROR) {
            failSpeech(request.id)
        }
    }

    private fun languageError(request: SpeakRequest, missingData: Boolean) {
        speaking = null
        // Reconnect on the next attempt so a newly installed voice or selected engine is used.
        releaseTts()
        val code = if (missingData) "language_missing" else "language_unsupported"
        val message = if (missingData) "voice.voiceDataForThisLanguageIsNot"
            else "voice.theCurrentSpeechEngineDoesNotSupport"
        request.result.error(code, message, null)
    }

    private fun finishSpeech(id: String?, success: Boolean) {
        val request = speaking ?: return
        if (request.id != id) return
        speaking = null
        request.result.success(success)
    }

    private fun failSpeech(id: String?, errorCode: Int? = null) {
        val request = speaking ?: return
        if (request.id != id) return
        if (errorCode == TextToSpeech.ERROR_NOT_INSTALLED_YET) {
            languageError(request, true)
            return
        }
        speaking = null
        request.result.error("tts", "voice.couldNotReadTheReplyAloud", null)
    }

    private fun stopSpeaking() {
        speaking?.result?.success(false)
        speaking = null
        tts?.stop()
    }

    private fun releaseTts() {
        ttsGeneration++
        tts?.shutdown()
        tts = null
        ttsReady = false
    }

    private fun openTtsSetup(installData: Boolean): Boolean {
        val intents = buildList {
            if (installData) add(Intent(TextToSpeech.Engine.ACTION_INSTALL_TTS_DATA))
            add(Intent("com.android.settings.TTS_SETTINGS"))
            add(Intent(Settings.ACTION_SETTINGS))
        }
        for (intent in intents) {
            try {
                startActivity(intent)
                stopSpeaking()
                releaseTts()
                return true
            } catch (_: ActivityNotFoundException) {
                // Some manufacturers expose only the main Settings screen.
            } catch (_: SecurityException) {
                // Try the next settings screen when a manufacturer restricts this activity.
            }
        }
        return false
    }

    override fun onDestroy() {
        cancelListening()
        stopSpeaking()
        releaseTts()
        super.onDestroy()
    }
}
