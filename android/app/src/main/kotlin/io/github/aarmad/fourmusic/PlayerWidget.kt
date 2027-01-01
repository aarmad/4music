package io.github.aarmad.fourmusic

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Shader
import android.os.Build
import android.os.Bundle
import android.util.SizeF
import android.view.KeyEvent
import android.view.View
import android.widget.RemoteViews
import com.ryanheise.audioservice.AudioServicePlugin
import com.ryanheise.audioservice.MediaButtonReceiver
import com.ryanheise.audioservice.StrictButtons
import java.util.concurrent.Executors

/** Widget de l'écran d'accueil : le morceau en cours et ses touches. */
class PlayerWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        // Après un redémarrage du téléphone, rien ne joue.
        if (!Bridge.awake) memory(context).edit().putBoolean("playing", false).apply()
        draw(context, manager, ids)
    }

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle?) =
        draw(context, manager, intArrayOf(id))

    companion object {
        private const val SIDE = 264

        /** Un changement à la fois, dans l'ordre. */
        private val work = Executors.newSingleThreadExecutor()

        private fun name(context: Context) = ComponentName(context, PlayerWidget::class.java)

        /** Ce qui joue, gardé pour redessiner le widget même appli fermée. */
        private fun memory(context: Context) = context.getSharedPreferences("widget", Context.MODE_PRIVATE)

        fun show(context: Context, title: String?, artist: String?, cover: String?, playing: Boolean) = work.execute {
            memory(context).edit().putString("title", title).putString("artist", artist).putString("cover", cover)
                .putBoolean("playing", playing).apply()
            AppWidgetManager.getInstance(context)?.let { draw(context, it, it.getAppWidgetIds(name(context))) }
        }

        /** Propose de poser le widget. Faux si l'écran d'accueil ne sait pas faire. */
        fun offer(context: Context): Boolean {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
            val manager = AppWidgetManager.getInstance(context) ?: return false
            return manager.isRequestPinAppWidgetSupported && manager.requestPinAppWidget(name(context), null, null)
        }

        private fun draw(context: Context, manager: AppWidgetManager, ids: IntArray) {
            if (ids.isEmpty()) return
            val memory = memory(context)
            val title = memory.getString("title", null)
            val playing = title != null && memory.getBoolean("playing", false)
            val cover = memory.getString("cover", null)?.let(::rounded)
            val open = PendingIntent.getActivity(
                context, 0, context.packageManager.getLaunchIntentForPackage(context.packageName), PendingIntent.FLAG_IMMUTABLE,
            )
            fun face(layout: Int, previous: Boolean): RemoteViews {
                val view = RemoteViews(context.packageName, layout)
                view.setOnClickPendingIntent(android.R.id.background, open)
                if (title == null) {
                    // Rien à jouer : tout le widget ouvre l'appli.
                    view.setViewVisibility(R.id.previous, View.GONE)
                    view.setViewVisibility(R.id.play, View.GONE)
                    view.setViewVisibility(R.id.next, View.GONE)
                } else {
                    view.setTextViewText(R.id.title, title)
                    view.setTextViewText(R.id.artist, memory.getString("artist", null))
                    if (cover != null) view.setImageViewBitmap(R.id.cover, cover)
                    view.setImageViewResource(R.id.play, if (playing) R.drawable.ic_pause else R.drawable.ic_lire)
                    view.setContentDescription(R.id.play, context.getString(if (playing) R.string.pause else R.string.lire))
                    view.setViewVisibility(R.id.previous, if (previous) View.VISIBLE else View.GONE)
                    view.setOnClickPendingIntent(R.id.previous, button(context, KeyEvent.KEYCODE_MEDIA_PREVIOUS))
                    view.setOnClickPendingIntent(R.id.play, button(context, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE))
                    view.setOnClickPendingIntent(R.id.next, button(context, KeyEvent.KEYCODE_MEDIA_NEXT))
                }
                return view
            }
            for (id in ids) manager.updateAppWidget(id, fit(manager, id, ::face))
        }

        /**
         * La forme qui convient à la place donnée. Sur un widget étroit, le
         * titre compte plus que « Précédent ».
         */
        private fun fit(manager: AppWidgetManager, id: Int, face: (Int, Boolean) -> RemoteViews): RemoteViews {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                return RemoteViews(
                    mapOf(
                        SizeF(160f, 48f) to face(R.layout.widget, false),
                        SizeF(320f, 48f) to face(R.layout.widget, true),
                        SizeF(240f, 112f) to face(R.layout.widget_haut, true),
                    ),
                )
            }
            val room = manager.getAppWidgetOptions(id)
            val width = room.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH)
            val tall = room.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT) >= 112
            return if (tall && width >= 240) face(R.layout.widget_haut, true) else face(R.layout.widget, width >= 320)
        }

        /** Même effet qu'une touche de casque : marche aussi appli fermée. */
        private fun button(context: Context, key: Int) = PendingIntent.getBroadcast(
            context, key,
            Intent(Intent.ACTION_MEDIA_BUTTON).setClass(context, Buttons::class.java)
                .putExtra(Intent.EXTRA_KEY_EVENT, KeyEvent(KeyEvent.ACTION_DOWN, key)),
            PendingIntent.FLAG_IMMUTABLE,
        )

        /** Pochette carrée aux coins arrondis, ou `null` si l'image est illisible. */
        private fun rounded(path: String): Bitmap? {
            val options = BitmapFactory.Options()
            options.inJustDecodeBounds = true
            BitmapFactory.decodeFile(path, options)
            options.inJustDecodeBounds = false
            options.inSampleSize = maxOf(1, minOf(options.outWidth, options.outHeight) / SIDE)
            val image = BitmapFactory.decodeFile(path, options) ?: return null
            val side = SIDE.toFloat()
            val scale = side / minOf(image.width, image.height)
            val place = Matrix()
            place.setScale(scale, scale)
            place.postTranslate((side - image.width * scale) / 2, (side - image.height * scale) / 2)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
            paint.shader = BitmapShader(image, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).also { it.setLocalMatrix(place) }
            val out = Bitmap.createBitmap(SIDE, SIDE, Bitmap.Config.ARGB_8888)
            Canvas(out).drawRoundRect(0f, 0f, side, side, side * .225f, side * .225f, paint)
            return out
        }
    }
}

/** Touches du widget, du casque et de la voiture. Elles réveillent l'appli fermée. */
class Buttons : MediaButtonReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        @Suppress("DEPRECATION")
        val key = intent?.getParcelableExtra<KeyEvent>(Intent.EXTRA_KEY_EVENT)?.keyCode
        // Rien à mettre en pause : réveiller l'appli lancerait la musique.
        if (StrictButtons.asleep() && (key == KeyEvent.KEYCODE_MEDIA_PAUSE || key == KeyEvent.KEYCODE_MEDIA_STOP)) return
        Bridge.attach(context, AudioServicePlugin.getFlutterEngine(context))
        super.onReceive(context, intent)
    }
}
