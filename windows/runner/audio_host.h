#ifndef RUNNER_AUDIO_HOST_H_
#define RUNNER_AUDIO_HOST_H_

#include <flutter/binary_messenger.h>

#include <memory>

// Joue la musique sous Windows, avec le lecteur du système. Branché sur les
// canaux de just_audio : l'appli s'en sert comme sur le téléphone.
//
// Le lecteur vit sur son propre fil : ouvrir un morceau prend parfois près
// d'une demi-seconde, et l'appli ne doit pas attendre. Quand Windows annonce
// un changement, on se contente de demander un compte rendu. Interroger le
// lecteur pendant son annonce bloque tout si un morceau est en train d'être
// chargé : chacun attend l'autre.
class AudioHost {
 public:
  explicit AudioHost(flutter::BinaryMessenger* messenger);
  ~AudioHost();

  AudioHost(const AudioHost&) = delete;
  AudioHost& operator=(const AudioHost&) = delete;

 private:
  class Impl;
  std::unique_ptr<Impl> impl_;
};

#endif  // RUNNER_AUDIO_HOST_H_
