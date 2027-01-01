package io.github.aarmad.fourmusic

import android.app.Activity
import android.app.PendingIntent
import android.content.ActivityNotFoundException
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.media.audiofx.AudioEffect
import android.net.ConnectivityManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.Parcelable
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.provider.OpenableColumns
import android.system.ErrnoException
import android.system.OsConstants
import android.util.Log
import com.ryanheise.audioservice.StrictButtons
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileNotFoundException
import java.io.FileOutputStream
import java.security.MessageDigest
import java.util.concurrent.Executors

/**
 * Ce que Dart ne sait pas faire seul : choisir et recevoir des fichiers, les
 * copier, et installer une mise à jour. Les fichiers d'origine sont seulement lus.
 */
object Bridge : MethodChannel.MethodCallHandler {
    private const val FILES = 4101
    private const val FOLDER = 4102
    private const val EQUALIZER = 4103
    private val extensions = setOf("mp3", "flac", "lrc", "m3u", "m3u8")

    private val work = Executors.newFixedThreadPool(2)
    private val main = Handler(Looper.getMainLooper())
    private lateinit var app: Context
    private var activity: Activity? = null
    private var engine: FlutterEngine? = null
    private var channel: MethodChannel? = null

    /** Piste audio du lecteur, zéro tant que rien n'a joué. */
    private var sound = 0

    /** Réponse attendue par Dart pendant qu'un choix est à l'écran. */
    private var choosing: MethodChannel.Result? = null
    private var installing: MethodChannel.Result? = null

    /** Fichiers reçus avant que Dart soit prêt. */
    private var early = emptyList<Map<String, String>>()
    private var ready = false

    /** Relie l'appli à son moteur, ouvert par sa fenêtre ou réveillé par une touche. */
    fun attach(context: Context, with: FlutterEngine) {
        app = context.applicationContext
        if (context is Activity) activity = context
        if (engine === with) return
        engine = with
        ready = false
        channel = MethodChannel(with.dartExecutor.binaryMessenger, "io.github.aarmad.fourmusic/android")
            .also { it.setMethodCallHandler(this) }
        // Dart peut tourner depuis un moment, réveillé par une voiture ou une montre.
        channel?.invokeMethod("attached", null)
    }

    /** Faux dans un programme qu'Android n'a réveillé que pour dessiner le widget. */
    val awake get() = engine != null

    fun detach(owner: Activity) {
        if (activity === owner) activity = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "takeShared" -> {
                ready = true
                result.success(early)
                early = emptyList()
            }
            "pickFiles" -> pick(
                result, FILES,
                Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
                    .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                    .putExtra(
                        Intent.EXTRA_MIME_TYPES,
                        arrayOf("audio/*", "text/*", "application/octet-stream", "application/lrc", "application/x-lrc", "application/x-mpegurl", "application/vnd.apple.mpegurl"),
                    ),
            )
            "pickOne" -> pick(
                result, FILES,
                Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                    .setType(call.argument<String>("type") ?: "*/*"),
            )
            "pickFolder" -> pick(
                result, FOLDER,
                // S'ouvre directement sur le dossier Musique, quand le téléphone le permet.
                Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
                    .putExtra("android.provider.extra.INITIAL_URI", Uri.parse("content://com.android.externalstorage.documents/document/primary%3AMusic")),
            )
            "copy" -> {
                val uri = Uri.parse(call.argument<String>("uri"))
                val target = File(call.argument<String>("target")!!)
                background(result) { copy(uri, target) }
            }
            "open" -> {
                runCatching {
                    activity?.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(call.argument<String>("url"))))
                }
                result.success(null)
            }
            "toBackground" -> result.success(activity?.moveTaskToBack(true) ?: false)
            // Depuis Android 12, une appli autorisée se remplace sans rien demander.
            "alone" -> result.success(
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && app.packageManager.canRequestPackageInstalls(),
            )
            "metered" -> result.success(
                (app.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager).isActiveNetworkMetered,
            )
            "sound" -> {
                sound = call.arguments as Int
                app.sendBroadcast(effects(AudioEffect.ACTION_OPEN_AUDIO_EFFECT_CONTROL_SESSION))
                result.success(null)
            }
            "widget" -> {
                val title = call.argument<String>("title")
                val artist = call.argument<String>("artist")
                val cover = call.argument<String>("cover")
                PlayerWidget.show(app, title, artist, cover, call.argument<Boolean>("playing") == true)
                result.success(null)
            }
            "offerWidget" -> result.success(PlayerWidget.offer(app))
            "strictButtons" -> {
                try {
                    StrictButtons.install()
                } catch (e: ReflectiveOperationException) {
                    // Les touches marchent quand même, mais elles basculent.
                    Log.w("4music", "Touches du casque", e)
                }
                result.success(null)
            }
            "equalizer" -> try {
                // Android veut savoir qui demande : sans attendre de réponse, il refuse.
                activity!!.startActivityForResult(effects(AudioEffect.ACTION_DISPLAY_AUDIO_EFFECT_CONTROL_PANEL), EQUALIZER)
                result.success(true)
            } catch (e: ActivityNotFoundException) {
                result.success(false)
            }
            "install" -> {
                val file = File(call.argument<String>("path")!!)
                if (call.argument<Boolean>("ask") == true) show(file, result) else install(file, result)
            }
            else -> result.notImplemented()
        }
    }

    /** Demande aux égaliseurs du téléphone, pour la piste audio de l'appli. */
    private fun effects(action: String) = Intent(action)
        .putExtra(AudioEffect.EXTRA_AUDIO_SESSION, sound)
        .putExtra(AudioEffect.EXTRA_PACKAGE_NAME, app.packageName)
        .putExtra(AudioEffect.EXTRA_CONTENT_TYPE, AudioEffect.CONTENT_TYPE_MUSIC)

    // --- Fichiers ---------------------------------------------------------------

    private fun pick(result: MethodChannel.Result, code: Int, intent: Intent) {
        // Un choix resté ouvert ne répondra plus.
        choosing?.success(null)
        choosing = result
        try {
            activity!!.startActivityForResult(intent, code)
        } catch (e: Exception) {
            choosing = null
            val message = if (e is ActivityNotFoundException) "Aucun gestionnaire de fichiers" else "Choix impossible"
            result.error("picker", message, null)
        }
    }

    /** Retour d'un choix. Faux si ce n'était pas le nôtre. */
    fun picked(code: Int, status: Int, data: Intent?): Boolean {
        if (code != FILES && code != FOLDER) return false
        val result = choosing ?: return true
        choosing = null
        if (status != Activity.RESULT_OK || data == null) {
            result.success(null)
            return true
        }
        background(result) {
            if (code == FOLDER) data.data?.let(::walk) ?: emptyList() else uris(data).map(::describe)
        }
        return true
    }

    /** Morceaux venus de « Partager » ou « Ouvrir avec ». */
    fun receive(intent: Intent?) {
        if (intent == null) return
        // Rouverte depuis les applis récentes, l'appli reçoit l'ancienne demande.
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        val from = when (intent.action) {
            Intent.ACTION_SEND, Intent.ACTION_SEND_MULTIPLE, Intent.ACTION_VIEW -> uris(intent)
            else -> emptyList()
        }.filter { it.scheme == "content" }
        if (from.isEmpty()) return
        // « Ouvrir avec » joue le morceau, « Partager » l'ajoute seulement.
        val more = if (intent.action == Intent.ACTION_VIEW) mapOf("play" to "1") else emptyMap()
        intent.action = Intent.ACTION_MAIN
        work.execute {
            val files = from.map { describe(it) + more }
            main.post { if (ready) channel?.invokeMethod("shared", files) else early = early + files }
        }
    }

    @Suppress("DEPRECATION")
    private fun uris(intent: Intent): List<Uri> {
        val out = LinkedHashSet<Uri>()
        intent.clipData?.let { clip -> for (i in 0 until clip.itemCount) clip.getItemAt(i).uri?.let(out::add) }
        if (intent.action == Intent.ACTION_SEND_MULTIPLE) {
            intent.getParcelableArrayListExtra<Parcelable>(Intent.EXTRA_STREAM)?.filterIsInstance<Uri>()?.let(out::addAll)
        } else {
            (intent.getParcelableExtra<Parcelable>(Intent.EXTRA_STREAM) as? Uri)?.let(out::add)
        }
        if (out.isEmpty()) intent.data?.let(out::add)
        return out.toList()
    }

    private fun describe(uri: Uri): Map<String, String> {
        var name: String? = null
        try {
            app.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                if (it.moveToFirst()) name = it.getString(0)
            }
        } catch (_: Exception) {
            // Certaines applis ne donnent pas le nom : l'adresse servira.
        }
        var shown = name ?: uri.lastPathSegment?.substringAfterLast('/') ?: "Morceau"
        if (extension(shown).isEmpty()) {
            when (app.contentResolver.getType(uri)) {
                "audio/mpeg", "audio/mp3" -> shown += ".mp3"
                "audio/flac", "audio/x-flac" -> shown += ".flac"
            }
        }
        return mapOf("name" to shown, "uri" to uri.toString())
    }

    private fun extension(name: String) = name.substringAfterLast('.', "").lowercase()

    /** Tous les morceaux et paroles d'un dossier, sous-dossiers compris. */
    private fun walk(tree: Uri): List<Map<String, String>> {
        val out = ArrayList<Triple<String, String, Uri>>()
        val todo = ArrayDeque(listOf(DocumentsContract.getTreeDocumentId(tree) to ""))
        while (todo.isNotEmpty()) {
            val (id, path) = todo.removeFirst()
            val columns = arrayOf(Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE)
            try {
                val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, id)
                app.contentResolver.query(children, columns, null, null, null)?.use {
                    while (it.moveToNext()) {
                        val child = it.getString(0) ?: continue
                        val name = it.getString(1) ?: continue
                        if (name.startsWith(".")) continue
                        if (it.getString(2) == Document.MIME_TYPE_DIR) {
                            todo.add(child to "$path/$name")
                        } else if (extension(name) in extensions) {
                            out.add(Triple(path, name, DocumentsContract.buildDocumentUriUsingTree(tree, child)))
                        }
                    }
                }
            } catch (_: Exception) {
                // Dossier illisible : les autres suivent.
            }
        }
        out.sortWith(compareBy({ it.first.lowercase() }, { it.second.lowercase() }))
        return out.map { (path, name, uri) -> mapOf("name" to name, "uri" to uri.toString(), "folder" to path) }
    }

    /** Copie [from] et rend son empreinte SHA-256. */
    private fun copy(from: Uri, target: File): String {
        val hash = MessageDigest.getInstance("SHA-256")
        val input = app.contentResolver.openInputStream(from) ?: throw FileNotFoundException(from.toString())
        input.use { source ->
            FileOutputStream(target).use { out ->
                val buffer = ByteArray(256 * 1024)
                while (true) {
                    val n = source.read(buffer)
                    if (n < 0) break
                    out.write(buffer, 0, n)
                    hash.update(buffer, 0, n)
                }
                out.fd.sync()
            }
        }
        return hash.digest().joinToString("") { "%02x".format(it) }
    }

    /** Fait [job] hors de l'écran, puis répond à Dart. */
    private fun background(result: MethodChannel.Result, job: () -> Any?) = work.execute {
        try {
            val value = job()
            main.post { result.success(value) }
        } catch (e: Exception) {
            val code = when {
                generateSequence<Throwable>(e) { it.cause }.any { it is ErrnoException && it.errno == OsConstants.ENOSPC } -> "full"
                e is SecurityException -> "denied"
                e is FileNotFoundException -> "missing"
                else -> "failed"
            }
            main.post { result.error(code, e.message, null) }
        }
    }

    // --- Mise à jour --------------------------------------------------------------

    /**
     * Ouvre l'écran d'installation d'Android : il demande son autorisation la
     * première fois, et propose de rouvrir l'appli à la fin.
     */
    private fun show(file: File, result: MethodChannel.Result) {
        try {
            activity!!.startActivity(
                Intent(Intent.ACTION_VIEW)
                    .setDataAndType(Uri.parse("content://${app.packageName}.maj/${file.name}"), UpdateProvider.APK)
                    .addFlags(
                        // Repart de zéro : une demande abandonnée resterait sinon devant.
                        Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK,
                    ),
            )
            result.success(null)
        } catch (e: Exception) {
            result.error("install", e.message, null)
        }
    }

    /** Remplace l'appli sans rien montrer. Android vérifie que la signature est la nôtre. */
    private fun install(file: File, result: MethodChannel.Result) = work.execute {
        try {
            val installer = app.packageManager.packageInstaller
            for (old in installer.mySessions) runCatching { installer.abandonSession(old.sessionId) }
            val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
            params.setAppPackageName(app.packageName)
            params.setSize(file.length())
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                params.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
            }
            val id = installer.createSession(params)
            installer.openSession(id).use { session ->
                session.openWrite("4music.apk", 0, file.length()).use { out ->
                    file.inputStream().use { it.copyTo(out, 256 * 1024) }
                    session.fsync(out)
                }
                var flags = PendingIntent.FLAG_UPDATE_CURRENT
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) flags = flags or PendingIntent.FLAG_MUTABLE
                val answer = PendingIntent.getBroadcast(app, id, Intent(app, InstallReceiver::class.java), flags)
                main.post { installing = result }
                session.commit(answer.intentSender)
            }
        } catch (e: Exception) {
            main.post {
                installing = null
                result.error("install", e.message, null)
            }
        }
    }

    @Suppress("DEPRECATION")
    fun installed(context: Context, intent: Intent) {
        when (val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            // Android veut un accord : on montre sa fenêtre.
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                val ask = intent.getParcelableExtra<Parcelable>(Intent.EXTRA_INTENT) as? Intent
                val from = activity
                if (ask != null && from != null) from.startActivity(ask) else finish("hidden", null)
            }
            PackageInstaller.STATUS_SUCCESS -> finish(null, null)
            PackageInstaller.STATUS_FAILURE_ABORTED -> finish("cancelled", null)
            else -> finish("install", "${intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)} ($status)")
        }
    }

    private fun finish(error: String?, message: String?) {
        val result = installing ?: return
        installing = null
        if (error == null) result.success(null) else result.error(error, message, null)
    }
}

/** Réponse d'Android à une installation. */
class InstallReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = Bridge.installed(context, intent)
}
