package com.ryanheise.audioservice;

import android.content.Intent;
import android.support.v4.media.session.MediaSessionCompat;
import android.view.KeyEvent;
import java.lang.reflect.Field;

/**
 * audio_service prend « Lecture » et « Pause » pour un seul bouton qui bascule.
 * Or des écouteurs qu'on retire envoient « Pause », et une voiture « Lecture » :
 * la première ne doit jamais lancer la musique, ni la seconde l'arrêter.
 */
public final class StrictButtons extends AudioService.MediaSessionCallback {
    private StrictButtons(AudioService service) {
        service.super();
    }

    /** Le service n'existe pas : rien ne joue et rien n'attend en pause. */
    public static boolean asleep() {
        return AudioService.instance == null;
    }

    /** Prend la place du comportement d'origine, que le service ne laisse pas régler. */
    public static void install() throws ReflectiveOperationException {
        AudioService service = AudioService.instance;
        if (service == null) return;
        Field session = AudioService.class.getDeclaredField("mediaSession");
        session.setAccessible(true);
        ((MediaSessionCompat) session.get(service)).setCallback(new StrictButtons(service));
    }

    @Override
    @SuppressWarnings("deprecation")
    public boolean onMediaButtonEvent(Intent intent) {
        KeyEvent event = intent.getParcelableExtra(Intent.EXTRA_KEY_EVENT);
        if (event != null && event.getAction() == KeyEvent.ACTION_DOWN) {
            switch (event.getKeyCode()) {
                case KeyEvent.KEYCODE_MEDIA_PLAY:
                    onPlay();
                    return true;
                case KeyEvent.KEYCODE_MEDIA_PAUSE:
                    onPause();
                    return true;
            }
        }
        return super.onMediaButtonEvent(intent);
    }
}
