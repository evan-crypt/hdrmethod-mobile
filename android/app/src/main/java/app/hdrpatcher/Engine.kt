package app.hdrpatcher

import android.annotation.SuppressLint
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.webkit.JavascriptInterface
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.net.URLConnection

enum class Phase { Empty, Loading, Ready, Converting, Done }

data class Row(val label: String, val value: String)

// Drives the FFmpeg engine running in a hidden WebView.
class Engine(private val context: Context) {
    var phase by mutableStateOf(Phase.Empty)
    var status by mutableStateOf("")
    var progress by mutableStateOf<Float?>(null)
    var startedAt by mutableLongStateOf(0L)
    var finishedIn by mutableLongStateOf(0L)

    var source by mutableStateOf<File?>(null)
    var rows by mutableStateOf(emptyList<Row>())
    var sdr by mutableStateOf(true)
    var inferred by mutableStateOf(false)
    var dimensionsOk by mutableStateOf(true)
    var encoder by mutableStateOf(true)
    var outputSize by mutableStateOf("")
    var downscaled by mutableStateOf(false)

    var intensity by mutableFloatStateOf(50f)
    var force by mutableStateOf(false)

    var output by mutableStateOf<File?>(null)
    var outputStats by mutableStateOf("")
    var error by mutableStateOf<String?>(null)
    var keepAwake: (Boolean) -> Unit = {}

    val webView: WebView = WebView(context)
    private val main = Handler(Looper.getMainLooper())
    private var loaded = false
    private var pending: String? = null
    @Volatile private var writer: FileOutputStream? = null
    @Volatile private var writing: File? = null

    val inbox = folder("inbox")
    val outbox = folder("output")

    val canConvert get() = phase == Phase.Ready && encoder && dimensionsOk && (sdr || force)
    val busy get() = phase == Phase.Loading || phase == Phase.Converting

    init {
        setup()
        load()
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun setup() {
        webView.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            val version = context.packageManager.getPackageInfo(context.packageName, 0).versionName
            userAgentString = "$userAgentString HDRPatcherApp/$version"
        }
        webView.addJavascriptInterface(this, "HDRBridge")
        webView.webViewClient = object : WebViewClient() {
            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
                if (request.url.host != HOST) return null
                return serve(request.url.path.orEmpty().trimStart('/'))
            }

            override fun onRenderProcessGone(view: WebView, detail: android.webkit.RenderProcessGoneDetail): Boolean {
                main.post { crashed() }
                return true
            }
        }
    }

    fun open(file: File) {
        cancelIfBusy()
        source = file
        rows = emptyList()
        force = false
        clearOutput()
        error = null
        status = "Reading video"
        phase = Phase.Loading
        run("engine.open(${JSONObject.quote(file.name)})")
    }

    fun convert() {
        if (!canConvert) return
        clearOutput()
        error = null
        progress = null
        status = "Preparing the encoder"
        startedAt = System.currentTimeMillis()
        phase = Phase.Converting
        keepAwake(true)
        run("engine.convert(${intensity.toInt()}, $force)")
    }

    fun cancel() {
        if (phase != Phase.Converting) return
        run("engine.cancel()")
        closeWriter(delete = true)
        keepAwake(false)
        progress = null
        phase = Phase.Ready
    }

    fun reset() {
        cancelIfBusy()
        source?.delete()
        source = null
        clearOutput()
        rows = emptyList()
        error = null
        phase = Phase.Empty
    }

    fun destroy() {
        webView.destroy()
    }

    private fun cancelIfBusy() {
        if (busy) run("engine.cancel()")
        closeWriter(delete = true)
        keepAwake(false)
    }

    private fun clearOutput() {
        output?.delete()
        output = null
        outputStats = ""
    }

    private fun load() {
        loaded = false
        webView.loadUrl("https://$HOST/engine.html")
    }

    private fun run(script: String) {
        if (loaded) webView.evaluateJavascript(script, null) else pending = script
    }

    private fun crashed() {
        val wasBusy = busy
        closeWriter(delete = true)
        keepAwake(false)
        load()
        source?.let { if (wasBusy || phase == Phase.Ready) open(it) }
        if (wasBusy) error = "The converter ran out of memory and stopped. Try a shorter or smaller video."
    }

    @JavascriptInterface
    fun post(json: String): String {
        val message = JSONObject(json)
        when (message.optString("type")) {
            // Chunks are written on the bridge thread to keep the UI free.
            "begin" -> {
                val file = File(outbox, message.optString("name", "video_HDR10.mp4"))
                file.delete()
                return try {
                    writer = FileOutputStream(file)
                    writing = file
                    main.post { status = "Finishing" }
                    "true"
                } catch (e: IOException) {
                    "false"
                }
            }
            "chunk" -> {
                val out = writer ?: return "false"
                return try {
                    out.write(Base64.decode(message.getString("data"), Base64.DEFAULT))
                    "true"
                } catch (e: Exception) {
                    "false"
                }
            }
            else -> main.post { handle(message) }
        }
        return "true"
    }

    private fun handle(message: JSONObject) {
        when (message.optString("type")) {
            "ready" -> {
                loaded = true
                encoder = message.optBoolean("encoder")
                pending?.let {
                    pending = null
                    webView.evaluateJavascript(it, null)
                }
            }
            "status" -> status = message.optString("text", status)
            "metadata" -> {
                val list = message.optJSONArray("rows")
                rows = (0 until (list?.length() ?: 0)).map {
                    val pair = list!!.getJSONArray(it)
                    Row(pair.getString(0), pair.getString(1))
                }
                sdr = message.optBoolean("sdr", true)
                inferred = message.optBoolean("inferred")
                dimensionsOk = message.optBoolean("dimensionsOk")
                encoder = message.optBoolean("encoder")
                outputSize = message.optString("output")
                downscaled = message.optBoolean("downscaled")
                phase = Phase.Ready
            }
            "progress" -> progress = message.optDouble("value").toFloat()
            "done" -> {
                val file = writing
                closeWriter(delete = false)
                output = file
                outputStats = message.optString("stats")
                finishedIn = System.currentTimeMillis() - startedAt
                keepAwake(false)
                phase = Phase.Done
            }
            "error" -> {
                closeWriter(delete = true)
                keepAwake(false)
                error = message.optString("text", "Something went wrong.")
                phase = if (phase == Phase.Loading || rows.isEmpty()) Phase.Empty else Phase.Ready
                if (phase == Phase.Empty) source = null
            }
        }
    }

    private fun closeWriter(delete: Boolean) {
        runCatching { writer?.close() }
        writer = null
        if (delete) writing?.delete()
        writing = null
    }

    private fun serve(path: String): WebResourceResponse {
        return try {
            val (stream, type) = if (path.startsWith("input/")) {
                val file = source ?: return missing()
                FileInputStream(file) to (URLConnection.guessContentTypeFromName(file.name) ?: "video/mp4")
            } else {
                context.assets.open("www/${path.ifEmpty { "engine.html" }}") to mime(path)
            }
            val charset = if (type.startsWith("text/")) "utf-8" else null
            WebResourceResponse(type, charset, 200, "OK", HEADERS, stream)
        } catch (e: IOException) {
            missing()
        }
    }

    private fun missing() =
        WebResourceResponse("text/plain", "utf-8", 404, "Not Found", HEADERS, ByteArrayInputStream(ByteArray(0)))

    private fun mime(path: String) = when (path.substringAfterLast('.').lowercase()) {
        "html" -> "text/html"
        "js", "mjs" -> "text/javascript"
        "wasm" -> "application/wasm"
        "json" -> "application/json"
        else -> URLConnection.guessContentTypeFromName(path) ?: "application/octet-stream"
    }

    private fun folder(name: String) = File(context.cacheDir, name).apply { mkdirs() }

    companion object {
        const val HOST = "appassets.androidplatform.net"
        private val HEADERS = mapOf(
            "Cross-Origin-Opener-Policy" to "same-origin",
            "Cross-Origin-Embedder-Policy" to "require-corp",
            "Cross-Origin-Resource-Policy" to "same-origin",
            "Cache-Control" to "no-store",
        )
    }
}
