// Analyse d'un MP3 ou d'un FLAC, en une seule lecture du fichier :
//   - son empreinte audio (Chromaprint), pour reconnaître le morceau ;
//   - son volume perçu (ITU-R BS.1770-4), pour que les morceaux se suivent au
//     même volume.
// Le fichier est ouvert en lecture seule.

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <new>
#include <numeric>
#include <string>
#include <vector>

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#define FM_EXPORT extern "C" __declspec(dllexport)
#else
#define FM_EXPORT extern "C" __attribute__((visibility("default")))
#endif

#define DR_MP3_IMPLEMENTATION
#define DR_MP3_FLOAT_OUTPUT
#include "dr_libs/dr_mp3.h"
#define DR_FLAC_IMPLEMENTATION
#define DR_FLAC_NO_OGG
#include "dr_libs/dr_flac.h"

#include "chromaprint/chromaprint.h"

namespace {

constexpr double kPi = 3.14159265358979323846;
constexpr int kPrintRate = 11025;       // fréquence attendue par Chromaprint
constexpr int kPrintSeconds = 120;      // AcoustID compare les deux premières minutes
constexpr int kChunk = 4096;

// --- Lecture ----------------------------------------------------------------

#ifdef _WIN32
std::wstring Wide(const char* text) {
  const int size = MultiByteToWideChar(CP_UTF8, 0, text, -1, nullptr, 0);
  std::wstring out(size > 0 ? size : 1, L'\0');
  if (size > 0) MultiByteToWideChar(CP_UTF8, 0, text, -1, out.data(), size);
  return out;
}
#endif

class Reader {
 public:
  Reader() = default;
  Reader(const Reader&) = delete;
  Reader& operator=(const Reader&) = delete;
  ~Reader() {
    if (flac_) drflac_close(flac_);
    if (mp3_open_) drmp3_uninit(mp3_.get());
  }

  bool Open(const char* path) {
#ifdef _WIN32
    const std::wstring name = Wide(path);
    flac_ = drflac_open_file_w(name.c_str(), nullptr);
#else
    flac_ = drflac_open_file(path, nullptr);
#endif
    if (flac_) {
      channels = flac_->channels;
      rate = flac_->sampleRate;
      return Usable();
    }
    mp3_.reset(new drmp3());
#ifdef _WIN32
    mp3_open_ = drmp3_init_file_w(mp3_.get(), name.c_str(), nullptr) != 0;
#else
    mp3_open_ = drmp3_init_file(mp3_.get(), path, nullptr) != 0;
#endif
    if (!mp3_open_) return false;
    channels = mp3_->channels;
    rate = mp3_->sampleRate;
    return Usable();
  }

  // Remplit `out` d'échantillons entrelacés, rend le nombre lu par canal.
  uint64_t Read(float* out, uint64_t frames) {
    return flac_ ? drflac_read_pcm_frames_f32(flac_, frames, out)
                 : drmp3_read_pcm_frames_f32(mp3_.get(), frames, out);
  }

  uint32_t channels = 0;
  uint32_t rate = 0;

 private:
  bool Usable() const {
    return channels >= 1 && channels <= 8 && rate >= 4000 && rate <= 768000;
  }

  drflac* flac_ = nullptr;
  std::unique_ptr<drmp3> mp3_;
  bool mp3_open_ = false;
};

// --- Volume perçu -----------------------------------------------------------

struct Biquad {
  double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
};

class Loudness {
 public:
  Loudness(uint32_t channels, uint32_t rate)
      : channels_(channels), step_(std::max(1u, rate / 10)), state_(channels * 4, 0.0), weight_(channels, 1.0) {
    // Filtre « K » : la tête renforce les aigus, puis on coupe l'extrême grave.
    {
      const double k = std::tan(kPi * 1681.974450955533 / rate), q = 0.7071752369554196;
      const double vh = std::pow(10.0, 3.999843853973347 / 20.0), vb = std::pow(vh, 0.4996667741545416);
      const double a0 = 1.0 + k / q + k * k;
      shelf_.b0 = (vh + vb * k / q + k * k) / a0;
      shelf_.b1 = 2.0 * (k * k - vh) / a0;
      shelf_.b2 = (vh - vb * k / q + k * k) / a0;
      shelf_.a1 = 2.0 * (k * k - 1.0) / a0;
      shelf_.a2 = (1.0 - k / q + k * k) / a0;
    }
    {
      const double k = std::tan(kPi * 38.13547087602444 / rate), q = 0.5003270373238773;
      const double a0 = 1.0 + k / q + k * k;
      pass_.b0 = 1.0;
      pass_.b1 = -2.0;
      pass_.b2 = 1.0;
      pass_.a1 = 2.0 * (k * k - 1.0) / a0;
      pass_.a2 = (1.0 - k / q + k * k) / a0;
    }
    if (channels == 1) weight_[0] = 2.0;  // un son mono sort des deux enceintes
    if (channels >= 6) {
      weight_[3] = 0.0;  // caisson de basses, ignoré par la norme
      for (uint32_t c = 4; c < channels; c++) weight_[c] = 1.41;
    }
  }

  void Add(const float* in, uint64_t frames) {
    for (uint64_t i = 0; i < frames; i++) {
      for (uint32_t c = 0; c < channels_; c++) {
        double* s = &state_[c * 4];
        const double x = in[i * channels_ + c];
        const double w = x - shelf_.a1 * s[0] - shelf_.a2 * s[1];
        const double y = shelf_.b0 * w + shelf_.b1 * s[0] + shelf_.b2 * s[1];
        s[1] = s[0];
        s[0] = w;
        const double v = y - pass_.a1 * s[2] - pass_.a2 * s[3];
        const double z = pass_.b0 * v + pass_.b1 * s[2] + pass_.b2 * s[3];
        s[3] = s[2];
        s[2] = v;
        sum_ += weight_[c] * z * z;
      }
      if (++filled_ == step_) {
        steps_.push_back(sum_ / step_);
        sum_ = 0;
        filled_ = 0;
        // Évite les nombres minuscules, très lents à calculer, après un silence.
        for (double& s : state_) {
          if (std::fabs(s) < 1e-15) s = 0;
        }
      }
    }
  }

  // En LUFS, ou NaN pour un fichier muet ou trop court.
  double Value() const {
    std::vector<double> blocks;
    for (size_t i = 0; i + 4 <= steps_.size(); i++) {
      const double e = (steps_[i] + steps_[i + 1] + steps_[i + 2] + steps_[i + 3]) / 4;
      if (e > Energy(-70)) blocks.push_back(e);
    }
    if (blocks.empty()) return std::nan("");
    const double gate = Mean(blocks) * 0.1;  // dix décibels sous la moyenne
    blocks.erase(std::remove_if(blocks.begin(), blocks.end(), [gate](double e) { return e <= gate; }), blocks.end());
    if (blocks.empty()) return std::nan("");
    return -0.691 + 10 * std::log10(Mean(blocks));
  }

 private:
  static double Energy(double lufs) { return std::pow(10.0, (lufs + 0.691) / 10.0); }
  static double Mean(const std::vector<double>& v) {
    return std::accumulate(v.begin(), v.end(), 0.0) / static_cast<double>(v.size());
  }

  uint32_t channels_;
  uint32_t step_;
  Biquad shelf_, pass_;
  std::vector<double> state_, weight_, steps_;
  double sum_ = 0;
  uint32_t filled_ = 0;
};

// --- Passage à 11 025 Hz ----------------------------------------------------

// Chromaprint n'écoute que jusqu'à 3 520 Hz : le filtre laisse passer jusque-là
// et coupe ce qui se replierait dessus.
class Resampler {
 public:
  explicit Resampler(uint32_t rate) {
    const uint32_t g = std::gcd(rate, static_cast<uint32_t>(kPrintRate));
    up_ = kPrintRate / g;
    down_ = rate / g;
    const double low = std::min<double>(rate, kPrintRate);
    const double cut = 0.48 * low / rate, width = 0.27 * low / rate;
    half_ = static_cast<int>(std::ceil((60.0 - 8.0) / (2.285 * 2 * kPi * width) / 2)) + 1;
    taps_ = 2 * half_;
    table_.resize(static_cast<size_t>(up_) * taps_);
    const double beta = 5.653;  // fenêtre de Kaiser, 60 dB
    for (uint32_t p = 0; p < up_; p++) {
      double total = 0;
      for (int i = 0; i < taps_; i++) {
        const double x = i - (half_ - 1) - static_cast<double>(p) / up_;
        const double r = x / half_;
        const double window = std::fabs(r) >= 1 ? 0 : Bessel(beta * std::sqrt(1 - r * r)) / Bessel(beta);
        const double sinc = x == 0 ? 2 * cut : std::sin(2 * kPi * cut * x) / (kPi * x);
        total += table_[p * taps_ + i] = static_cast<float>(sinc * window);
      }
      for (int i = 0; i < taps_; i++) table_[p * taps_ + i] = static_cast<float>(table_[p * taps_ + i] / total);
    }
    input_.assign(half_ - 1, 0.f);
  }

  void Add(const float* in, size_t count, std::vector<int16_t>* out) {
    input_.insert(input_.end(), in, in + count);
    Run(out);
  }

  void End(std::vector<int16_t>* out) {
    input_.insert(input_.end(), half_, 0.f);
    Run(out);
  }

 private:
  void Run(std::vector<int16_t>* out) {
    while (at_ + taps_ <= input_.size()) {
      const float* h = &table_[static_cast<size_t>(phase_) * taps_];
      const float* x = &input_[at_];
      float sum = 0;
      for (int i = 0; i < taps_; i++) sum += h[i] * x[i];
      out->push_back(static_cast<int16_t>(std::lrintf(std::min(32767.f, std::max(-32768.f, sum * 32768.f)))));
      phase_ += down_;
      at_ += phase_ / up_;
      phase_ %= up_;
    }
    const size_t used = std::min(at_, input_.size());
    input_.erase(input_.begin(), input_.begin() + used);
    at_ -= used;
  }

  static double Bessel(double x) {
    double sum = 1, term = 1;
    for (int k = 1; k < 40; k++) {
      term *= (x / (2 * k)) * (x / (2 * k));
      sum += term;
    }
    return sum;
  }

  uint32_t up_ = 1, down_ = 1, phase_ = 0;
  int half_ = 0, taps_ = 0;
  std::vector<float> table_, input_;
  size_t at_ = 0;
};

class Print {
 public:
  explicit Print(uint32_t rate) : resampler_(rate), ctx_(chromaprint_new(CHROMAPRINT_ALGORITHM_DEFAULT)) {
    ok_ = ctx_ && chromaprint_start(ctx_, kPrintRate, 1);
  }
  ~Print() {
    if (ctx_) chromaprint_free(ctx_);
  }
  Print(const Print&) = delete;
  Print& operator=(const Print&) = delete;

  void Add(const float* in, uint64_t frames, uint32_t channels) {
    mono_.resize(frames);
    for (uint64_t i = 0; i < frames; i++) {
      float sum = 0;
      for (uint32_t c = 0; c < channels; c++) sum += in[i * channels + c];
      mono_[i] = sum / channels;
    }
    resampler_.Add(mono_.data(), frames, &low_);
    Feed();
  }

  char* End() {
    resampler_.End(&low_);
    Feed();
    if (!ok_ || !chromaprint_finish(ctx_)) return nullptr;
    char* text = nullptr;
    if (!chromaprint_get_fingerprint(ctx_, &text)) return nullptr;
    return text;
  }

 private:
  void Feed() {
    if (ok_ && !low_.empty()) ok_ = chromaprint_feed(ctx_, low_.data(), static_cast<int>(low_.size())) != 0;
    low_.clear();
  }

  Resampler resampler_;
  ChromaprintContext* ctx_;
  bool ok_;
  std::vector<float> mono_;
  std::vector<int16_t> low_;
};

}  // namespace

struct FmAnalysis {
  double seconds;    // durée exacte, connue seulement si tout le fichier est lu
  double loudness;   // LUFS, ou NaN
  char* print;       // empreinte audio, ou null
};

enum { kWantPrint = 1, kWantLoudness = 2 };

// Rend 0 si tout va bien, 1 si le fichier est illisible, 2 faute de mémoire.
FM_EXPORT int32_t fm_analyse(const char* path, int32_t wanted, FmAnalysis* out) {
  out->seconds = 0;
  out->loudness = std::nan("");
  out->print = nullptr;
  try {
    Reader reader;
    if (!reader.Open(path)) return 1;
    std::unique_ptr<Loudness> loudness;
    std::unique_ptr<Print> print;
    if (wanted & kWantLoudness) loudness.reset(new Loudness(reader.channels, reader.rate));
    if (wanted & kWantPrint) print.reset(new Print(reader.rate));
    std::vector<float> chunk(static_cast<size_t>(kChunk) * reader.channels);
    const uint64_t limit = static_cast<uint64_t>(reader.rate) * kPrintSeconds;
    uint64_t total = 0;
    for (;;) {
      const uint64_t n = reader.Read(chunk.data(), kChunk);
      if (n == 0) break;
      if (loudness) loudness->Add(chunk.data(), n);
      if (print && total < limit) print->Add(chunk.data(), std::min(n, limit - total), reader.channels);
      total += n;
      if (!loudness && total >= limit) break;
    }
    if (total == 0) return 1;
    out->seconds = static_cast<double>(total) / reader.rate;
    if (loudness) out->loudness = loudness->Value();
    if (print) out->print = print->End();
    return 0;
  } catch (const std::bad_alloc&) {
    return 2;
  }
}

FM_EXPORT void fm_release(FmAnalysis* out) {
  if (out->print) chromaprint_dealloc(out->print);
  out->print = nullptr;
}
