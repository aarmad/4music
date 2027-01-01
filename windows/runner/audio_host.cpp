#include "audio_host.h"

#include <flutter/encodable_value.h>
#include <flutter/event_channel.h>
#include <flutter/event_stream_handler_functions.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>

// Windows donne ce nom à une macro, ce qui gêne les en-têtes suivants.
#undef GetCurrentTime

#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Media.Core.h>
#include <winrt/Windows.Media.Playback.h>
#include <winrt/Windows.Storage.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdlib>
#include <deque>
#include <functional>
#include <map>
#include <mutex>
#include <optional>
#include <string>
#include <thread>
#include <utility>
#include <vector>

namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using winrt::Windows::Foundation::TimeSpan;
using winrt::Windows::Media::Core::MediaSource;
using winrt::Windows::Media::Playback::MediaPlaybackItem;
using winrt::Windows::Media::Playback::MediaPlaybackList;
using winrt::Windows::Media::Playback::MediaPlaybackSession;
using winrt::Windows::Media::Playback::MediaPlaybackState;
using winrt::Windows::Media::Playback::MediaPlayer;
using winrt::Windows::Media::Playback::MediaPlayerAudioCategory;
using winrt::Windows::Storage::StorageFile;

using Clock = std::chrono::steady_clock;
using Job = std::function<void()>;
using Result = flutter::MethodResult<EncodableValue>;
using Sink = flutter::EventSink<EncodableValue>;

// États, dans l'ordre attendu par just_audio.
constexpr int kLoading = 1;
constexpr int kReady = 3;
constexpr int kCompleted = 4;

constexpr auto kLookAgain = std::chrono::milliseconds(50);
constexpr auto kLongestLoad = std::chrono::seconds(15);
constexpr auto kLongPause = std::chrono::seconds(1);

// Fait faire un travail au fil de l'appli, le seul qui peut lui répondre.
class AppThread {
 public:
  AppThread() {
    WNDCLASSW type{};
    type.lpfnWndProc = &AppThread::OnMessage;
    type.hInstance = GetModuleHandleW(nullptr);
    type.lpszClassName = L"4musicAudio";
    RegisterClassW(&type);
    window_ = CreateWindowExW(0, type.lpszClassName, L"", 0, 0, 0, 0, 0,
                              HWND_MESSAGE, nullptr, type.hInstance, nullptr);
    SetWindowLongPtrW(window_, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
  }

  void Post(Job job) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (window_ == nullptr) return;
    jobs_.push_back(std::move(job));
    PostMessageW(window_, kRun, 0, 0);
  }

  // Depuis le fil de l'appli. Ce qui restait à faire est oublié.
  void Close() {
    std::deque<Job> forgotten;
    HWND window = nullptr;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      std::swap(window, window_);
      forgotten.swap(jobs_);
    }
    if (window != nullptr) DestroyWindow(window);
  }

 private:
  static constexpr UINT kRun = WM_APP + 1;

  static LRESULT CALLBACK OnMessage(HWND window, UINT message, WPARAM wparam,
                                    LPARAM lparam) {
    if (message != kRun) return DefWindowProcW(window, message, wparam, lparam);
    auto* self = reinterpret_cast<AppThread*>(
        GetWindowLongPtrW(window, GWLP_USERDATA));
    if (self != nullptr) self->RunOne();
    return 0;
  }

  void RunOne() {
    Job job;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      if (jobs_.empty()) return;
      job = std::move(jobs_.front());
      jobs_.pop_front();
    }
    job();
  }

  std::mutex mutex_;
  std::deque<Job> jobs_;
  HWND window_ = nullptr;
};

// Le fil du lecteur et sa file de travaux.
class AudioThread {
 public:
  AudioThread() : shared_(std::make_shared<Shared>()) {
    std::thread([shared = shared_] { Run(*shared); }).detach();
  }

  void Post(Job job, Clock::duration delay = Clock::duration::zero()) {
    {
      std::lock_guard<std::mutex> lock(shared_->mutex);
      if (shared_->stopping) return;
      shared_->jobs.emplace(Clock::now() + delay, std::move(job));
    }
    shared_->wake.notify_one();
  }

  // Fait un dernier travail puis s'arrête. Si Windows ne répond plus, l'appli
  // se ferme quand même au bout de deux secondes.
  void Stop(Job last) {
    std::unique_lock<std::mutex> lock(shared_->mutex);
    shared_->jobs.clear();
    shared_->jobs.emplace(Clock::now(), std::move(last));
    shared_->stopping = true;
    shared_->wake.notify_one();
    shared_->over.wait_for(lock, std::chrono::seconds(2),
                           [this] { return shared_->done; });
  }

 private:
  struct Shared {
    std::mutex mutex;
    std::condition_variable wake;
    std::condition_variable over;
    // Rangés par heure. À heure égale, l'ordre d'arrivée est gardé.
    std::multimap<Clock::time_point, Job> jobs;
    bool stopping = false;
    bool done = false;
  };

  static void Run(Shared& shared) {
    winrt::init_apartment();
    std::unique_lock<std::mutex> lock(shared.mutex);
    while (true) {
      if (shared.jobs.empty()) {
        if (shared.stopping) break;
        shared.wake.wait(lock);
        continue;
      }
      const auto first = shared.jobs.begin();
      if (first->first > Clock::now()) {
        shared.wake.wait_until(lock, Clock::time_point(first->first));
        continue;
      }
      Job job = std::move(first->second);
      shared.jobs.erase(first);
      lock.unlock();
      try {
        job();
      } catch (...) {
        // Un refus de Windows ne doit jamais fermer l'appli.
      }
      job = nullptr;
      lock.lock();
    }
    shared.done = true;
    shared.over.notify_all();
  }

  std::shared_ptr<Shared> shared_;
};

// Réponse attendue par l'appli, donnée une seule fois.
class Answer {
 public:
  Answer() = default;
  Answer(std::shared_ptr<AppThread> app, std::shared_ptr<Result> result)
      : app_(std::move(app)), result_(std::move(result)) {}

  void Ok(EncodableMap value = {}) {
    Give([value = std::move(value)](Result& to) {
      to.Success(EncodableValue(value));
    });
  }

  void Fail(const std::string& code, const std::string& message) {
    Give([code, message](Result& to) { to.Error(code, message); });
  }

 private:
  void Give(std::function<void(Result&)> say) {
    if (!result_) return;
    app_->Post([to = std::move(result_), say = std::move(say)] { say(*to); });
    result_ = nullptr;
  }

  std::shared_ptr<AppThread> app_;
  std::shared_ptr<Result> result_;
};

const EncodableValue* Find(const EncodableMap& map, const char* name) {
  const auto found = map.find(EncodableValue(name));
  if (found == map.end() || found->second.IsNull()) return nullptr;
  return &found->second;
}

template <typename T>
const T* FindAs(const EncodableMap& map, const char* name) {
  const auto* value = Find(map, name);
  return value == nullptr ? nullptr : std::get_if<T>(value);
}

std::optional<int64_t> Whole(const EncodableMap& map, const char* name) {
  if (const auto* brief = FindAs<int32_t>(map, name)) return *brief;
  if (const auto* wide = FindAs<int64_t>(map, name)) return *wide;
  return std::nullopt;
}

// Windows compte en dixièmes de microseconde, l'appli en microsecondes.
int64_t Micro(TimeSpan time) { return time.count() / 10; }
TimeSpan Span(int64_t micro) { return TimeSpan(micro * 10); }

// « file:///C:/Mes%20titres/a.flac » donne « C:\Mes titres\a.flac ». Donner
// l'adresse telle quelle à Windows échoue dès qu'elle contient un accent.
winrt::hstring PathOf(const std::string& uri) {
  const std::string start = "file://";
  std::string path;
  size_t i = 0;
  if (uri.rfind(start, 0) == 0) {
    i = start.size();
    if (i < uri.size() && uri[i] == '/') {
      ++i;
    } else {
      path = "\\\\";  // Dossier d'un autre ordinateur.
    }
  }
  for (; i < uri.size(); ++i) {
    if (uri[i] == '%' && i + 2 < uri.size()) {
      const std::string code = uri.substr(i + 1, 2);
      path += static_cast<char>(std::strtol(code.c_str(), nullptr, 16));
      i += 2;
    } else {
      path += uri[i] == '/' ? '\\' : uri[i];
    }
  }
  return winrt::to_hstring(path);
}

// Sur le fil audio : attend que Windows ait trouvé le fichier.
MediaPlaybackItem Open(const EncodableValue& child) {
  const auto* map = std::get_if<EncodableMap>(&child);
  const auto* uri = map == nullptr ? nullptr : FindAs<std::string>(*map, "uri");
  if (uri == nullptr) throw winrt::hresult_invalid_argument();
  const auto file = StorageFile::GetFileFromPathAsync(PathOf(*uri)).get();
  return MediaPlaybackItem(MediaSource::CreateFromStorageFile(file));
}

// Un lecteur. Tout se passe sur le fil audio, sauf Ask et Soon.
class Player : public std::enable_shared_from_this<Player> {
 public:
  using Send = std::function<void(EncodableMap)>;

  // [send] reçoit l'avancée, [change] ce que Windows a changé de lui-même.
  Player(std::shared_ptr<AudioThread> audio, Send send, Send change)
      : audio_(std::move(audio)),
        send_(std::move(send)),
        change_(std::move(change)) {}

  void Start() {
    player_ = MediaPlayer();
    // Les touches multimédia passent par audio_service.
    player_.CommandManager().IsEnabled(false);
    player_.AudioCategory(MediaPlayerAudioCategory::Media);

    const auto session = player_.PlaybackSession();
    const auto ask = Asker();
    on_state_ = session.PlaybackStateChanged(winrt::auto_revoke, ask);
    on_length_ = session.NaturalDurationChanged(winrt::auto_revoke, ask);
    on_position_ = session.PositionChanged(winrt::auto_revoke, ask);
    on_sought_ = session.SeekCompleted(
        winrt::auto_revoke, Later([](Player& me) {
          me.sought_.reset();
          me.Report();
        }));
    on_opened_ = player_.MediaOpened(winrt::auto_revoke, Later([](Player& me) {
                                       me.opened_ = true;
                                       me.Report();
                                     }));
    // Une seule fois, à la fin du dernier morceau de la liste.
    on_ended_ = player_.MediaEnded(winrt::auto_revoke, Later([](Player& me) {
                                     if (!me.ready_) return;
                                     me.ended_ = true;
                                     me.Report();
                                   }));
    on_failed_ = player_.MediaFailed(
        winrt::auto_revoke,
        [self = weak_from_this()](auto&&, auto&& args) {
          const winrt::hresult code = args.ExtendedErrorCode();
          if (const auto me = self.lock()) {
            me->Soon([code](Player& p) { p.Failed(code); });
          }
        });
  }

  void Handle(const std::string& method, const EncodableMap& args,
              Answer answer) {
    if (!player_) {
      // Certaines éditions de Windows n'ont pas de lecteur audio.
      return answer.Fail(closed_ ? "abort" : "0", "Lecteur audio indisponible");
    }
    if (method == "load") {
      try {
        Load(args, std::move(answer));
      } catch (const winrt::hresult_error& error) {
        Failed(error.code());
      }
      return;
    }
    try {
      if (method == "play") {
        wanted_ = true;
        cut_ = heard_ = false;
        if (ready_ || start_ == 0) player_.Play();
      } else if (method == "pause") {
        wanted_ = cut_ = false;
        player_.Pause();
      } else if (method == "seek") {
        Seek(args);
      } else if (method == "setVolume") {
        if (const auto* volume = FindAs<double>(args, "volume")) {
          player_.Volume(std::clamp(*volume, 0.0, 1.0));
        }
      } else if (method == "setSpeed") {
        if (const auto* speed = FindAs<double>(args, "speed")) {
          speed_ = *speed;
          if (ready_) player_.PlaybackSession().PlaybackRate(speed_);
        }
      } else if (method == "concatenatingInsertAll") {
        Insert(args);
      } else if (method == "concatenatingRemoveRange") {
        Remove(args);
      }
      answer.Ok();
      Report(true);
    } catch (const winrt::hresult_error& error) {
      answer.Fail(std::to_string(error.code()), Said(error.code()));
    }
  }

  void Close() {
    closed_ = true;
    ++loads_;
    loading_.Fail("abort", "Lecteur fermé");
    on_state_.revoke();
    on_length_.revoke();
    on_position_.revoke();
    on_sought_.revoke();
    on_opened_.revoke();
    on_ended_.revoke();
    on_failed_.revoke();
    Release();
    if (player_) player_.Close();
    player_ = nullptr;
  }

  // Depuis n'importe quel fil : demande un compte rendu. Plusieurs demandes
  // rapprochées n'en font qu'un.
  void Ask() {
    if (asked_.exchange(true)) return;
    audio_->Post([self = weak_from_this()] {
      const auto me = self.lock();
      if (!me) return;
      me->asked_ = false;
      me->Report();
    });
  }

 private:
  using Act = std::function<void(Player&)>;

  // Depuis n'importe quel fil : agit bientôt, sauf si un autre morceau est
  // demandé entre-temps.
  void Soon(Act act, Clock::duration delay = Clock::duration::zero()) {
    audio_->Post(
        [self = weak_from_this(), loads = loads_.load(), act = std::move(act)] {
          const auto me = self.lock();
          if (me && me->player_ && loads == me->loads_) act(*me);
        },
        delay);
  }

  // Réactions aux annonces de Windows : elles ne touchent pas au lecteur.
  auto Asker() {
    return [self = weak_from_this()](auto&&...) {
      if (const auto me = self.lock()) me->Ask();
    };
  }

  auto Later(Act act) {
    return [self = weak_from_this(), act = std::move(act)](auto&&...) {
      if (const auto me = self.lock()) me->Soon(act);
    };
  }

  void Load(const EncodableMap& args, Answer answer) {
    ++loads_;
    loading_.Fail("abort", "Un autre morceau est demandé");
    loading_ = std::move(answer);
    Release();
    start_ = std::max<int64_t>(0, Whole(args, "initialPosition").value_or(0));

    const auto* source = FindAs<EncodableMap>(args, "audioSource");
    const auto* children =
        source == nullptr ? nullptr : FindAs<EncodableList>(*source, "children");
    if (children == nullptr || children->empty()) {
      player_.Source(nullptr);
      return loading_.Ok();
    }

    index_ = static_cast<uint32_t>(
        std::max<int64_t>(0, Whole(args, "initialIndex").value_or(0)));
    MediaPlaybackList list;
    // Un fichier déjà joué est libéré, pour pouvoir être supprimé.
    list.MaxPlayedItemsToKeepOpen(0u);
    for (const auto& child : *children) {
      try {
        list.Items().Append(Open(child));
      } catch (const winrt::hresult_error&) {
        // Un morceau suivant introuvable n'empêche pas de jouer celui-ci :
        // l'appli le verra à son tour.
        if (list.Items().Size() <= index_) throw;
        break;
      }
    }
    index_ = std::min(index_, list.Items().Size() - 1);
    first_ = list.Items().GetAt(index_);
    if (index_ > 0) list.StartingItem(first_);
    on_item_ = list.CurrentItemChanged(winrt::auto_revoke, Asker());
    on_item_failed_ = list.ItemFailed(
        winrt::auto_revoke, [self = weak_from_this()](auto&&, auto&& args) {
          const MediaPlaybackItem item = args.Item();
          const winrt::hresult code = args.Error().ExtendedError();
          if (const auto me = self.lock()) {
            me->Soon([item, code](Player& p) {
              // Un morceau suivant abîmé est simplement sauté par Windows.
              if (item == p.first_) p.Failed(code);
            });
          }
        });
    list_ = list;
    player_.Source(list);
    if (wanted_ && start_ == 0) player_.Play();
    Report(true);
    WaitUntilReady();
  }

  // Oublie la liste en cours.
  void Release() {
    on_item_.revoke();
    on_item_failed_.revoke();
    list_ = nullptr;
    first_ = nullptr;
    sought_.reset();
    paused_at_.reset();
    ready_ = opened_ = ended_ = heard_ = cut_ = false;
  }

  // Aucune annonce ne dit à coup sûr « prêt » : on regarde régulièrement.
  void WaitUntilReady() {
    const auto limit = Clock::now() + kLongestLoad;
    const auto turn = ++waits_;
    Look(limit, turn);
  }

  void Look(Clock::time_point limit, int turn) {
    Soon(
        [limit, turn](Player& me) {
          if (me.ready_ || !me.list_ || turn != me.waits_) return;
          me.Report();
          if (me.ready_) return;
          if (Clock::now() > limit) return me.Failed(HRESULT_FROM_WIN32(ERROR_TIMEOUT));
          me.Look(limit, turn);
        },
        kLookAgain);
  }

  void Failed(winrt::hresult code) {
    if (ready_) {
      // Coupé en pleine lecture : l'appli passe au suivant.
      EncodableMap event = Event(kReady, Micro(player_.PlaybackSession().Position()));
      event[EncodableValue("errorCode")] = EncodableValue(static_cast<int32_t>(code));
      event[EncodableValue("errorMessage")] = EncodableValue(Said(code));
      return send_(std::move(event));
    }
    loading_.Fail(std::to_string(static_cast<int32_t>(code)), Said(code));
    Release();
    player_.Source(nullptr);
  }

  static std::string Said(winrt::hresult code) {
    return winrt::to_string(winrt::hresult_error(code).message());
  }

  void Seek(const EncodableMap& args) {
    if (!list_) return;
    const auto count = list_.Items().Size();
    const auto to = std::max<int64_t>(0, Whole(args, "position").value_or(0));
    const auto asked = Whole(args, "index");
    const auto index = asked ? static_cast<uint32_t>(*asked) : index_;
    if (index < count && (ended_ || index != index_)) {
      // Liste terminée ou autre morceau : Windows le rouvre.
      ended_ = ready_ = opened_ = false;
      sought_.reset();
      index_ = index;
      start_ = to;
      first_ = list_.Items().GetAt(index);
      list_.MoveTo(index);
      if (wanted_ && to == 0) player_.Play();
      WaitUntilReady();
    } else if (!ready_) {
      start_ = to;
    } else {
      GoTo(to);
    }
  }

  void GoTo(int64_t position) {
    player_.PlaybackSession().Position(Span(position));
    sought_ = position;
    sought_at_ = Clock::now();
  }

  void Insert(const EncodableMap& args) {
    const auto* children = FindAs<EncodableList>(args, "children");
    if (!list_ || children == nullptr) return;
    const auto items = list_.Items();
    auto at = static_cast<uint32_t>(
        std::clamp<int64_t>(Whole(args, "index").value_or(items.Size()), 0, items.Size()));
    for (const auto& child : *children) {
      try {
        items.InsertAt(at, Open(child));
      } catch (const winrt::hresult_error&) {
        return;  // Introuvable : l'appli le verra à son tour.
      }
      ++at;
    }
  }

  void Remove(const EncodableMap& args) {
    if (!list_) return;
    const auto items = list_.Items();
    const auto from = std::max<int64_t>(0, Whole(args, "startIndex").value_or(0));
    auto to = std::min<int64_t>(items.Size(), Whole(args, "endIndex").value_or(0));
    while (to > from) items.RemoveAt(static_cast<uint32_t>(--to));
  }

  // Dit à l'appli où en est la lecture. Entre deux comptes rendus, elle fait
  // avancer le temps toute seule : on ne parle que s'il y a du nouveau.
  void Report(bool anyway = false) {
    if (!player_ || !list_) return;
    const auto session = player_.PlaybackSession();
    const auto state = session.PlaybackState();
    const auto item = list_.CurrentItem();
    const bool open = item && item.Source().IsOpen() &&
                      state != MediaPlaybackState::None &&
                      state != MediaPlaybackState::Opening &&
                      (opened_ || session.NaturalDuration().count() > 0);
    if (open && !ready_) {
      ready_ = true;
      if (speed_ != 1) session.PlaybackRate(speed_);
      if (start_ > 0) GoTo(std::exchange(start_, 0));
      if (wanted_) player_.Play();
      EncodableMap answer;
      if (const auto length = Length(item)) {
        answer[EncodableValue("duration")] = EncodableValue(*length);
      }
      loading_.Ok(std::move(answer));
      anyway = true;
    }
    if (item && ready_) {
      const auto index = list_.CurrentItemIndex();
      if (index < list_.Items().Size()) index_ = index;
    }
    if (sought_ && Clock::now() - sought_at_ > std::chrono::seconds(1)) {
      sought_.reset();
    }
    NoticePause(state);

    const int step = ended_ ? kCompleted : ready_ ? kReady : kLoading;
    const int64_t position = !ready_   ? start_
                             : sought_ ? *sought_
                                       : Micro(session.Position());
    const bool moving = state == MediaPlaybackState::Playing;
    // Ce que l'appli affiche en ce moment, d'après le dernier compte rendu.
    auto shown = told_.position;
    if (told_.step == kReady && wanted_) {
      shown += static_cast<int64_t>(
          std::chrono::duration<double, std::micro>(Clock::now() - told_.at).count() * speed_);
    }
    if (!anyway && step == told_.step && index_ == told_.index &&
        moving == told_.moving && std::abs(position - shown) < 80'000) {
      return;
    }
    told_ = {step, index_, moving, position, Clock::now()};
    send_(Event(step, position));
  }

  // Windows peut arrêter la musique de lui-même, au débranchement d'un casque
  // par exemple. L'appli doit le savoir, sinon elle croit que ça joue encore.
  // Une pause courte, ou avant le premier son, est normale.
  void NoticePause(MediaPlaybackState state) {
    if (state == MediaPlaybackState::Playing) {
      paused_at_.reset();
      heard_ = true;
      if (cut_) Changed(true);
    } else if (state != MediaPlaybackState::Paused || !ready_ || ended_ ||
               !wanted_ || !heard_) {
      paused_at_.reset();
    } else if (!paused_at_) {
      paused_at_ = Clock::now();
      Soon([](Player& me) { me.Report(); }, kLongPause + kLookAgain);
    } else if (Clock::now() - *paused_at_ > kLongPause) {
      paused_at_.reset();
      Changed(false);
    }
  }

  // Lecture arrêtée ou reprise par Windows, sans que l'appli l'ait demandé.
  void Changed(bool playing) {
    cut_ = !playing;
    wanted_ = playing;
    change_({{EncodableValue("playing"), EncodableValue(playing)}});
  }

  EncodableMap Event(int step, int64_t position) {
    const auto now = std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::system_clock::now().time_since_epoch());
    EncodableMap event{
        {EncodableValue("processingState"), EncodableValue(step)},
        {EncodableValue("updatePosition"), EncodableValue(position)},
        {EncodableValue("updateTime"), EncodableValue(static_cast<int64_t>(now.count()))},
        {EncodableValue("bufferedPosition"), EncodableValue(position)},
        {EncodableValue("currentIndex"), EncodableValue(static_cast<int32_t>(index_))},
    };
    if (const auto item = list_ ? list_.CurrentItem() : nullptr) {
      if (const auto length = Length(item)) {
        event[EncodableValue("duration")] = EncodableValue(*length);
      }
    }
    return event;
  }

  // Windows arrondit la durée des FLAC à la seconde du dessous. Une durée ronde
  // n'est donc pas donnée : l'appli garde celle lue dans le fichier.
  static std::optional<int64_t> Length(const MediaPlaybackItem& item) {
    const auto length = item.Source().Duration();
    if (!length) return std::nullopt;
    const auto micro = Micro(length.Value());
    if (micro <= 0 || micro % 1'000'000 == 0) return std::nullopt;
    return micro;
  }

  const std::shared_ptr<AudioThread> audio_;
  const Send send_;
  const Send change_;

  MediaPlayer player_{nullptr};
  MediaPlaybackList list_{nullptr};
  // Le morceau attendu : s'il échoue, c'est le chargement qui échoue.
  MediaPlaybackItem first_{nullptr};
  uint32_t index_ = 0;

  // Réponse en attente au dernier chargement.
  Answer loading_;
  // Change à chaque chargement, pour ignorer les annonces du précédent.
  std::atomic<int> loads_{0};
  int waits_ = 0;
  std::atomic<bool> asked_{false};

  // Lecture demandée par l'appli. Elle tient d'un morceau à l'autre.
  bool wanted_ = false;
  // Le son demandé est parti, puis Windows l'a coupé.
  bool heard_ = false;
  bool cut_ = false;
  std::optional<Clock::time_point> paused_at_;
  bool closed_ = false;
  bool opened_ = false;
  bool ready_ = false;
  bool ended_ = false;
  double speed_ = 1;
  // Où commencer, une fois le morceau prêt.
  int64_t start_ = 0;
  // Position demandée, tant que Windows n'y est pas encore.
  std::optional<int64_t> sought_;
  Clock::time_point sought_at_;

  // Dernier compte rendu.
  struct {
    int step = 0;
    uint32_t index = 0;
    bool moving = false;
    int64_t position = 0;
    Clock::time_point at;
  } told_;

  MediaPlaybackSession::PlaybackStateChanged_revoker on_state_;
  MediaPlaybackSession::NaturalDurationChanged_revoker on_length_;
  MediaPlaybackSession::PositionChanged_revoker on_position_;
  MediaPlaybackSession::SeekCompleted_revoker on_sought_;
  MediaPlayer::MediaOpened_revoker on_opened_;
  MediaPlayer::MediaEnded_revoker on_ended_;
  MediaPlayer::MediaFailed_revoker on_failed_;
  MediaPlaybackList::CurrentItemChanged_revoker on_item_;
  MediaPlaybackList::ItemFailed_revoker on_item_failed_;
};

}  // namespace

// Sur le fil de l'appli : reçoit les demandes et les passe au fil audio.
class AudioHost::Impl {
 public:
  explicit Impl(flutter::BinaryMessenger* messenger)
      : messenger_(messenger),
        app_(std::make_shared<AppThread>()),
        audio_(std::make_shared<AudioThread>()),
        channel_(messenger, "com.ryanheise.just_audio.methods",
                 &flutter::StandardMethodCodec::GetInstance()) {
    channel_.SetMethodCallHandler([this](const auto& call, auto result) {
      HandleCall(call, std::move(result));
    });
  }

  ~Impl() {
    channel_.SetMethodCallHandler(nullptr);
    std::vector<std::shared_ptr<Player>> players;
    for (auto& [id, line] : lines_) {
      Unplug(line);
      players.push_back(line.player);
    }
    audio_->Stop([players] {
      for (const auto& player : players) player->Close();
    });
    app_->Close();
  }

 private:
  // Ce qui relie un lecteur à l'appli.
  struct Line {
    std::unique_ptr<flutter::MethodChannel<EncodableValue>> methods;
    std::unique_ptr<flutter::EventChannel<EncodableValue>> events;
    std::unique_ptr<flutter::EventChannel<EncodableValue>> data;
    std::shared_ptr<Player> player;
  };

  void HandleCall(const flutter::MethodCall<EncodableValue>& call,
                  std::unique_ptr<Result> result) {
    const auto* args = std::get_if<EncodableMap>(call.arguments());
    const auto* id = args == nullptr ? nullptr : FindAs<std::string>(*args, "id");
    if (call.method_name() == "init" && id != nullptr) {
      Remove(*id);
      Add(*id);
    } else if (call.method_name() == "disposePlayer" && id != nullptr) {
      Remove(*id);
    } else if (call.method_name() == "disposeAllPlayers") {
      while (!lines_.empty()) Remove(std::string(lines_.begin()->first));
    } else {
      return result->NotImplemented();
    }
    result->Success(EncodableValue(EncodableMap()));
  }

  void Add(const std::string& id) {
    const auto& codec = flutter::StandardMethodCodec::GetInstance();
    const auto name = [&id](const char* what) {
      return "com.ryanheise.just_audio." + std::string(what) + "." + id;
    };
    Line line;
    const auto events = std::make_shared<std::unique_ptr<Sink>>();
    const auto data = std::make_shared<std::unique_ptr<Sink>>();
    line.player =
        std::make_shared<Player>(audio_, Sender(events), Sender(data));
    line.events = std::make_unique<flutter::EventChannel<EncodableValue>>(
        messenger_, name("events"), &codec);
    line.events->SetStreamHandler(Listener(events));
    line.data = std::make_unique<flutter::EventChannel<EncodableValue>>(
        messenger_, name("data"), &codec);
    line.data->SetStreamHandler(Listener(data));
    line.methods = std::make_unique<flutter::MethodChannel<EncodableValue>>(
        messenger_, name("methods"), &codec);
    line.methods->SetMethodCallHandler(
        [this, player = line.player](const auto& call, auto result) {
          const auto* args = std::get_if<EncodableMap>(call.arguments());
          Answer answer(app_, std::shared_ptr<Result>(std::move(result)));
          audio_->Post([player, method = call.method_name(),
                        args = args == nullptr ? EncodableMap() : *args, answer] {
            player->Handle(method, args, answer);
          });
        });
    audio_->Post([player = line.player] { player->Start(); });
    lines_[id] = std::move(line);
  }

  using Holder = std::shared_ptr<std::unique_ptr<Sink>>;

  // Envoie à l'appli, depuis n'importe quel fil, si elle écoute.
  Player::Send Sender(Holder sink) {
    return [app = app_, sink](EncodableMap event) {
      app->Post([sink, event = std::move(event)] {
        if (*sink) (*sink)->Success(EncodableValue(event));
      });
    };
  }

  static std::unique_ptr<flutter::StreamHandler<EncodableValue>> Listener(Holder sink) {
    return std::make_unique<flutter::StreamHandlerFunctions<EncodableValue>>(
        [sink](const EncodableValue*, std::unique_ptr<Sink>&& to) {
          *sink = std::move(to);
          return nullptr;
        },
        [sink](const EncodableValue*) {
          *sink = nullptr;
          return nullptr;
        });
  }

  void Remove(const std::string& id) {
    const auto found = lines_.find(id);
    if (found == lines_.end()) return;
    Unplug(found->second);
    audio_->Post([player = found->second.player] { player->Close(); });
    lines_.erase(found);
  }

  static void Unplug(Line& line) {
    line.methods->SetMethodCallHandler(nullptr);
    line.events->SetStreamHandler(nullptr);
    line.data->SetStreamHandler(nullptr);
  }

  flutter::BinaryMessenger* messenger_;
  std::shared_ptr<AppThread> app_;
  std::shared_ptr<AudioThread> audio_;
  flutter::MethodChannel<EncodableValue> channel_;
  std::map<std::string, Line> lines_;
};

AudioHost::AudioHost(flutter::BinaryMessenger* messenger)
    : impl_(std::make_unique<Impl>(messenger)) {}

AudioHost::~AudioHost() = default;
