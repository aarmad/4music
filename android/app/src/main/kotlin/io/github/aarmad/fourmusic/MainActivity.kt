package io.github.aarmad.fourmusic

import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.view.View
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine

/** Fenêtre de l'appli. Le moteur, lui, continue de vivre avec la musique. */
class MainActivity : AudioServiceActivity() {
    /** Android refait la fenêtre d'une appli qu'il avait arrêtée. */
    private var again = false

    override fun onCreate(savedInstanceState: Bundle?) {
        again = savedInstanceState != null
        hold()
        super.onCreate(savedInstanceState)
        dress()
    }

    /** D'un bord à l'autre, même si Dart, réveillé avant la fenêtre, n'a pas pu le demander. */
    @Suppress("DEPRECATION")
    private fun dress() {
        window.statusBarColor = Color.TRANSPARENT
        window.navigationBarColor = Color.TRANSPARENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) window.isNavigationBarContrastEnforced = false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.setDecorFitsSystemWindows(false)
        } else {
            window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_LAYOUT_STABLE or
                View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
        }
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        hold()
    }

    /** Un téléphone se tient droit. Une tablette tourne comme elle veut. */
    private fun hold() {
        requestedOrientation = if (resources.configuration.smallestScreenWidthDp < 600) {
            ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
        } else {
            ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        Bridge.attach(this, flutterEngine)
        // Sinon, le morceau reçu la première fois rejouerait à chaque retour.
        if (!again) Bridge.receive(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        Bridge.receive(intent)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (!Bridge.picked(requestCode, resultCode, data)) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    override fun onDestroy() {
        Bridge.detach(this)
        super.onDestroy()
    }
}
