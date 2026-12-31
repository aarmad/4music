#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>
#include <string>
#include <vector>

#include "audio_host.h"
#include "win32_window.h"

// Fenêtre de l'appli. Elle demande à l'appli avant de se fermer, sait se
// cacher près de l'horloge, et reçoit les fichiers ouverts depuis Windows.
class FlutterWindow : public Win32Window {
 public:
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

  // Passe la main à une fenêtre déjà ouverte. Rend faux s'il n'y en a pas.
  static bool HandOver(const std::vector<std::string>& arguments);

 protected:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  using Value = flutter::EncodableValue;

  void HandleCall(const flutter::MethodCall<Value>& call,
                  std::unique_ptr<flutter::MethodResult<Value>> result);
  void Send(const std::string& method, Value argument = Value());

  // Position et taille, dans les unités de l'écran.
  Value Placement();
  void Place(const flutter::EncodableMap& spot);
  void Reveal();
  void ColorTitleBar();

  void AddTray();
  void RemoveTray();
  void ShowTrayMenu();

  flutter::DartProject project_;
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<flutter::MethodChannel<Value>> channel_;
  std::unique_ptr<AudioHost> audio_;

  bool maximized_ = false;
  bool in_tray_ = false;
  bool playing_ = false;
  std::wstring tip_ = L"4music";
  UINT taskbar_created_ = 0;
  // Moment d'une demande de fermeture restée sans réponse, ou 0.
  ULONGLONG asked_ = 0;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
