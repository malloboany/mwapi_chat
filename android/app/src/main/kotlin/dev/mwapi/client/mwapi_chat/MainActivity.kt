package dev.mwapi.client.mwapi_chat

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.pdf.PdfRenderer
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
import java.io.File
import java.util.Locale

class MainActivity : FlutterActivity() {
    private lateinit var voice: MethodChannel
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
            if (call.method != "extractPdfText") {
                result.notImplemented()
            } else if (Build.VERSION.SDK_INT < 35) {
                result.success(null)
            } else {
                val bytes = call.arguments as? ByteArray
                if (bytes == null || bytes.size > 10 * 1024 * 1024) result.success(null)
                else Thread {
                    val text = extractPdfText(bytes)
                    runOnUiThread { result.success(text) }
                }.start()
            }
        }
        voice = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mwapi/voice")
        voice.setMethodCallHandler { call, result ->
            when (call.method) {
                "listen" -> {
                    val id = call.argument<Int>("id")
                    val language = call.argument<String>("language") ?: "ar-SY"
                    if (id == null) result.error("voice", "طلب الصوت غير صالح.", null)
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
            request.result.error("unavailable", "خدمة التعرف على الكلام غير متوفرة على الجهاز.", null)
            return
        }
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            permissionRequest = request
            requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), 71)
        } else startRecognition(request)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != 71) return
        val request = permissionRequest ?: return
        permissionRequest = null
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) startRecognition(request)
        else request.result.error("permission", "اسمح للتطبيق باستخدام الميكروفون.", null)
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
                        SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "لم أسمع كلاماً واضحاً. حاول مرة أخرى."
                        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "اسمح باستخدام الميكروفون."
                        SpeechRecognizer.ERROR_NETWORK, SpeechRecognizer.ERROR_NETWORK_TIMEOUT -> "تعذّر الاتصال بخدمة التعرف على الكلام."
                        else -> "تعذّر التعرف على الكلام. تحقق من إعدادات اللغة والصوت."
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
            request.result.error("listen", "تعذّر تشغيل الميكروفون.", null)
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
                        speaking?.result?.error("tts_unavailable", "خدمة قراءة النصوص غير متوفرة على الجهاز.", null)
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
        val message = if (missingData) "ملفات الصوت لهذه اللغة غير مثبتة على الجهاز."
            else "محرك قراءة النصوص الحالي لا يدعم هذه اللغة."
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
        request.result.error("tts", "تعذّر تشغيل قراءة الرد صوتياً.", null)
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
