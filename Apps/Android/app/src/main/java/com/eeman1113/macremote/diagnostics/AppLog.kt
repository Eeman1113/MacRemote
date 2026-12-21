package com.eeman1113.macremote.diagnostics

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Process
import android.util.Log
import androidx.core.content.FileProvider
import java.io.File
import java.io.PrintWriter
import java.io.StringWriter
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.Executors

/**
 * The app's own diagnostic log. Lines go to logcat and to a small rotating file in app storage,
 * so they survive restarts and crashes. Users can share a report from Macs › Help.
 *
 * Never log secrets: no pairing keys, nonces, proofs or typed text.
 */
object AppLog {
    private const val MAX_FILE_BYTES = 256 * 1024L
    private const val MAX_SHARE_CHARS = 400_000

    private val writer = Executors.newSingleThreadExecutor { Thread(it, "MacRemote-log").apply { isDaemon = true } }
    private val time = SimpleDateFormat("MM-dd HH:mm:ss.SSS", Locale.US)
    private lateinit var dir: File
    private lateinit var appContext: Context

    /** Extra live state for reports (phase, Macs found…), set by the client. */
    @Volatile var stateSummary: () -> String = { "" }

    private val current get() = File(dir, "current.log")
    private val previous get() = File(dir, "previous.log")
    private val crash get() = File(dir, "crash.log")

    fun init(context: Context) {
        appContext = context.applicationContext
        dir = File(appContext.filesDir, "logs").apply { mkdirs() }
        val defaultHandler = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, error ->
            // Write synchronously: the process is about to die.
            runCatching {
                crash.writeText("${time.format(Date())} CRASH on thread ${thread.name}\n${stackTrace(error)}")
            }
            defaultHandler?.uncaughtException(thread, error)
        }
        i("App", "Started ${versionName()} on Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT}), ${Build.MANUFACTURER} ${Build.MODEL}")
    }

    fun i(tag: String, message: String) = write('I', tag, message, null)
    fun w(tag: String, message: String, error: Throwable? = null) = write('W', tag, message, error)
    fun e(tag: String, message: String, error: Throwable? = null) = write('E', tag, message, error)

    private fun write(level: Char, tag: String, message: String, error: Throwable?) {
        when (level) {
            'E' -> Log.e(tag, message, error)
            'W' -> Log.w(tag, message, error)
            else -> Log.i(tag, message)
        }
        if (!::dir.isInitialized) return
        val line = buildString {
            append(time.format(Date())).append(' ').append(level).append(' ').append(tag).append(": ").append(message)
            if (error != null) append('\n').append(stackTrace(error).trimEnd())
            append('\n')
        }
        writer.execute {
            runCatching {
                if (current.length() > MAX_FILE_BYTES) {
                    previous.delete()
                    current.renameTo(previous)
                }
                current.appendText(line)
            }
        }
    }

    /** Full plain-text report: device info, live state, last crash, our log files and our logcat. */
    fun buildReport(): String {
        // Make sure queued lines are on disk first.
        runCatching { writer.submit {}.get() }
        val report = StringBuilder()
        report.appendLine("MacRemote for Android — diagnostic log")
        report.appendLine("Generated: ${Date()}")
        report.appendLine("App: ${versionName()}")
        report.appendLine("Android: ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})")
        report.appendLine("Device: ${Build.MANUFACTURER} ${Build.MODEL} (${Build.DEVICE})")
        report.appendLine("Network: ${networkSummary()}")
        runCatching { stateSummary() }.getOrNull()?.takeIf { it.isNotBlank() }?.let { report.appendLine(it) }
        if (crash.exists()) {
            report.appendLine().appendLine("===== LAST CRASH =====").appendLine(crash.readText())
        }
        report.appendLine().appendLine("===== APP LOG =====")
        if (previous.exists()) report.append(previous.readText())
        if (current.exists()) report.append(current.readText())
        report.appendLine().appendLine("===== LOGCAT (this app) =====").appendLine(logcat())
        val text = report.toString()
        // Keep the end (most recent) if it's huge.
        return if (text.length <= MAX_SHARE_CHARS) text else "…(trimmed)…\n" + text.takeLast(MAX_SHARE_CHARS)
    }

    /** Opens the system share sheet with the report as text and as a .txt attachment. */
    fun share(context: Context) {
        val report = buildReport()
        val file = File(File(appContext.cacheDir, "shared").apply { mkdirs() }, "MacRemote-log.txt")
        file.writeText(report)
        val uri = FileProvider.getUriForFile(appContext, "${appContext.packageName}.logs", file)
        val send = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_SUBJECT, "MacRemote Android log")
            // Some apps reject very long text extras; the attachment always has everything.
            putExtra(Intent.EXTRA_TEXT, if (report.length <= 90_000) report else report.takeLast(90_000))
            putExtra(Intent.EXTRA_STREAM, uri)
            clipData = ClipData.newUri(appContext.contentResolver, "MacRemote log", uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        context.startActivity(Intent.createChooser(send, "Share MacRemote log").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    fun copyToClipboard(context: Context) {
        val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        val report = buildReport()
        clipboard.setPrimaryClip(ClipData.newPlainText("MacRemote log", if (report.length <= 90_000) report else report.takeLast(90_000)))
    }

    fun clear() {
        runCatching { writer.submit { current.delete(); previous.delete(); crash.delete() }.get() }
        i("App", "Log cleared")
    }

    private fun logcat(): String = runCatching {
        val process = ProcessBuilder("logcat", "-d", "-v", "time", "-t", "800", "--pid=${Process.myPid()}")
            .redirectErrorStream(true).start()
        process.inputStream.bufferedReader().readText().also { process.waitFor() }
    }.getOrElse { "unavailable: ${it.message}" }

    private fun networkSummary(): String = runCatching {
        val cm = appContext.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val caps = cm.getNetworkCapabilities(cm.activeNetwork) ?: return@runCatching "none"
        listOfNotNull(
            "Wi-Fi".takeIf { caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) },
            "cellular".takeIf { caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) },
            "ethernet".takeIf { caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) },
            "VPN".takeIf { caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) },
        ).joinToString(", ").ifEmpty { "other" }
    }.getOrElse { "unknown" }

    private fun versionName(): String = runCatching {
        val info = appContext.packageManager.getPackageInfo(appContext.packageName, 0)
        @Suppress("DEPRECATION")
        "${info.versionName} (${if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()})"
    }.getOrElse { "?" }

    private fun stackTrace(error: Throwable): String = StringWriter().also { error.printStackTrace(PrintWriter(it)) }.toString()
}
