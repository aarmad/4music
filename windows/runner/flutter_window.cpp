#include "flutter_window.h"

#include <dwmapi.h>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {

constexpr UINT kTrayMessage = WM_APP + 1;
constexpr UINT kQuitMessage = WM_APP + 2;
constexpr ULONG_PTR kFilesMark = 0x344D7573;
constexpr int kMinWidth = 380;
constexpr int kMinHeight = 640;

std::wstring Wide(const std::string& text) {
  if (text.empty()) return std::wstring();
  const int size = MultiByteToWideChar(CP_UTF8, 0, text.data(),
                                       static_cast<int>(text.size()), nullptr, 0);
  std::wstring out(size, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()),
                      out.data(), size);
  return out;
}

int Number(const flutter::EncodableMap& map, const char* name, int fallback) {
  const auto at = map.find(flutter::EncodableValue(name));
  if (at == map.end()) return fallback;
  if (const auto* narrow = std::get_if<int32_t>(&at->second)) return *narrow;
  if (const auto* wide = std::get_if<int64_t>(&at->second)) {
    return static_cast<int>(*wide);
  }
  return fallback;
}

NOTIFYICONDATAW TrayData(HWND window) {
  NOTIFYICONDATAW data = {};
  data.cbSize = sizeof(data);
  data.hWnd = window;
  data.uID = 1;
  return data;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::HandOver(const std::vector<std::string>& arguments) {
  // Les essais ont leur propre dossier et leur propre fenêtre.
  if (GetEnvironmentVariableW(L"FOURMUSIC_DATA", nullptr, 0) != 0) return false;
  // Gardé ouvert jusqu'à la fin du programme, exprès.
  CreateMutexW(nullptr, FALSE, L"io.github.aarmad.fourmusic");
  if (GetLastError() != ERROR_ALREADY_EXISTS) return false;
  HWND other = nullptr;
  for (int i = 0; i < 30 && other == nullptr; ++i) {
    other = FindWindowW(kWindowClassName, nullptr);
    if (other == nullptr) Sleep(100);
  }
  if (other == nullptr) return false;
  DWORD process = 0;
  GetWindowThreadProcessId(other, &process);
  AllowSetForegroundWindow(process);
  std::string paths;
  for (const auto& argument : arguments) {
    if (!argument.empty() && argument[0] != '-') paths += argument + "\n";
  }
  COPYDATASTRUCT data = {};
  data.dwData = kFilesMark;
  data.cbData = static_cast<DWORD>(paths.size());
  data.lpData = paths.data();
  SendMessageTimeoutW(other, WM_COPYDATA, 0, reinterpret_cast<LPARAM>(&data),
                      SMTO_ABORTIFHUNG, 3000, nullptr);
  return true;
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  audio_ = std::make_unique<AudioHost>(flutter_controller_->engine()->messenger());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  channel_ = std::make_unique<flutter::MethodChannel<Value>>(
      flutter_controller_->engine()->messenger(),
      "io.github.aarmad.fourmusic/window",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) { HandleCall(call, std::move(result)); });
  taskbar_created_ = RegisterWindowMessageW(L"TaskbarCreated");
  ColorTitleBar();

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    ShowWindow(GetHandle(), maximized_ ? SW_SHOWMAXIMIZED : SW_SHOWNORMAL);
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  RemoveTray();
  channel_ = nullptr;
  audio_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::Send(const std::string& method, Value argument) {
  if (channel_) {
    channel_->InvokeMethod(method, std::make_unique<Value>(std::move(argument)));
  }
}

void FlutterWindow::HandleCall(
    const flutter::MethodCall<Value>& call,
    std::unique_ptr<flutter::MethodResult<Value>> result) {
  const auto& name = call.method_name();
  const auto* map = std::get_if<flutter::EncodableMap>(call.arguments());
  if (name == "place") {
    if (map != nullptr) Place(*map);
  } else if (name == "show") {
    Reveal();
  } else if (name == "hide") {
    asked_ = 0;
    AddTray();
    ShowWindow(GetHandle(), SW_HIDE);
  } else if (name == "quit") {
    // Plus tard : on est encore à l'intérieur d'un appel de l'appli.
    PostMessage(GetHandle(), kQuitMessage, 0, 0);
  } else if (name == "now") {
    if (map != nullptr) {
      const auto title = map->find(Value("title"));
      const auto playing = map->find(Value("playing"));
      if (title != map->end()) {
        if (const auto* text = std::get_if<std::string>(&title->second)) {
          tip_ = Wide(*text);
        }
      }
      if (playing != map->end()) {
        if (const auto* on = std::get_if<bool>(&playing->second)) playing_ = *on;
      }
      SetWindowTextW(GetHandle(), tip_.c_str());
      if (in_tray_) AddTray();
    }
  } else {
    result->NotImplemented();
    return;
  }
  result->Success();
}

flutter::EncodableValue FlutterWindow::Placement() {
  WINDOWPLACEMENT placement = {};
  placement.length = sizeof(placement);
  GetWindowPlacement(GetHandle(), &placement);
  const RECT& r = placement.rcNormalPosition;
  const bool wide = IsZoomed(GetHandle()) != 0 ||
                    (IsIconic(GetHandle()) != 0 &&
                     (placement.flags & WPF_RESTORETOMAXIMIZED) != 0);
  return Value(flutter::EncodableMap{
      {Value("x"), Value(static_cast<int>(r.left))},
      {Value("y"), Value(static_cast<int>(r.top))},
      {Value("w"), Value(static_cast<int>(r.right - r.left))},
      {Value("h"), Value(static_cast<int>(r.bottom - r.top))},
      {Value("max"), Value(wide ? 1 : 0)},
  });
}

void FlutterWindow::Place(const flutter::EncodableMap& spot) {
  RECT r;
  r.left = Number(spot, "x", 0);
  r.top = Number(spot, "y", 0);
  r.right = r.left + Number(spot, "w", 0);
  r.bottom = r.top + Number(spot, "h", 0);
  if (r.right - r.left < 200 || r.bottom - r.top < 200) return;
  // Un écran débranché depuis ne doit pas laisser la fenêtre introuvable.
  if (MonitorFromRect(&r, MONITOR_DEFAULTTONULL) == nullptr) return;
  maximized_ = Number(spot, "max", 0) == 1;
  WINDOWPLACEMENT placement = {};
  placement.length = sizeof(placement);
  placement.showCmd = SW_HIDE;
  placement.rcNormalPosition = r;
  SetWindowPlacement(GetHandle(), &placement);
}

void FlutterWindow::Reveal() {
  HWND window = GetHandle();
  RemoveTray();
  if (IsIconic(window)) {
    ShowWindow(window, SW_RESTORE);
  } else if (!IsWindowVisible(window)) {
    ShowWindow(window, IsZoomed(window) ? SW_SHOWMAXIMIZED : SW_SHOW);
  }
  SetForegroundWindow(window);
}

// Barre de titre à la couleur du décor. Sans effet avant Windows 11.
void FlutterWindow::ColorTitleBar() {
  const COLORREF back = RGB(0x18, 0x34, 0x47);
  const COLORREF text = RGB(0xFF, 0xFF, 0xFF);
  DwmSetWindowAttribute(GetHandle(), 35, &back, sizeof(back));
  DwmSetWindowAttribute(GetHandle(), 36, &text, sizeof(text));
}

void FlutterWindow::AddTray() {
  NOTIFYICONDATAW data = TrayData(GetHandle());
  data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  data.uCallbackMessage = kTrayMessage;
  data.hIcon = static_cast<HICON>(
      LoadImageW(GetModuleHandle(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON),
                 IMAGE_ICON, GetSystemMetrics(SM_CXSMICON),
                 GetSystemMetrics(SM_CYSMICON), LR_SHARED));
  wcsncpy_s(data.szTip, tip_.c_str(), _TRUNCATE);
  if (in_tray_ && Shell_NotifyIconW(NIM_MODIFY, &data)) return;
  in_tray_ = Shell_NotifyIconW(NIM_ADD, &data) != 0;
}

void FlutterWindow::RemoveTray() {
  if (!in_tray_) return;
  NOTIFYICONDATAW data = TrayData(GetHandle());
  Shell_NotifyIconW(NIM_DELETE, &data);
  in_tray_ = false;
}

void FlutterWindow::ShowTrayMenu() {
  HMENU menu = CreatePopupMenu();
  AppendMenuW(menu, MF_STRING, 1, L"Ouvrir");
  AppendMenuW(menu, MF_STRING, 2, playing_ ? L"Pause" : L"Jouer");
  AppendMenuW(menu, MF_STRING, 3, L"Morceau suivant");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, 4, L"Quitter");
  SetMenuDefaultItem(menu, 1, FALSE);
  POINT at;
  GetCursorPos(&at);
  // Sans cela, le menu ne se referme pas quand on clique ailleurs.
  SetForegroundWindow(GetHandle());
  const int picked = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY, at.x,
                                    at.y, 0, GetHandle(), nullptr);
  DestroyMenu(menu);
  switch (picked) {
    case 1:
      Reveal();
      break;
    case 2:
      Send("toggle");
      break;
    case 3:
      Send("next");
      break;
    case 4:
      Send("leave", Placement());
      break;
  }
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (taskbar_created_ != 0 && message == taskbar_created_ && in_tray_) {
    // L'Explorateur a redémarré : l'icône est à remettre.
    in_tray_ = false;
    AddTray();
    return 0;
  }
  switch (message) {
    case WM_CLOSE: {
      // L'appli décide : se cacher si la musique joue, sinon quitter.
      const ULONGLONG now = GetTickCount64();
      if (!channel_ || (asked_ != 0 && now - asked_ > 3000)) break;
      if (asked_ == 0) asked_ = now;
      Send("close", Placement());
      return 0;
    }
    case WM_QUERYENDSESSION:
      Send("ending", Placement());
      return TRUE;
    case WM_ENDSESSION:
      if (wparam) DestroyWindow(hwnd);
      return 0;
    case kQuitMessage:
      DestroyWindow(hwnd);
      return 0;
    case kTrayMessage:
      if (LOWORD(lparam) == WM_LBUTTONUP) Reveal();
      if (LOWORD(lparam) == WM_RBUTTONUP) ShowTrayMenu();
      return 0;
    case WM_COPYDATA: {
      const auto* data = reinterpret_cast<const COPYDATASTRUCT*>(lparam);
      if (data == nullptr || data->dwData != kFilesMark) break;
      Reveal();
      if (data->cbData > 0 && data->lpData != nullptr) {
        flutter::EncodableList paths;
        const std::string all(static_cast<const char*>(data->lpData), data->cbData);
        size_t from = 0;
        while (from < all.size()) {
          const size_t to = all.find('\n', from);
          if (to == std::string::npos) break;
          if (to > from) paths.push_back(Value(all.substr(from, to - from)));
          from = to + 1;
        }
        if (!paths.empty()) Send("opened", Value(paths));
      }
      return TRUE;
    }
    case WM_GETMINMAXINFO: {
      const UINT dpi = GetDpiForWindow(hwnd);
      RECT r = {0, 0, MulDiv(kMinWidth, dpi, 96), MulDiv(kMinHeight, dpi, 96)};
      AdjustWindowRectExForDpi(&r, WS_OVERLAPPEDWINDOW, FALSE, 0, dpi);
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      info->ptMinTrackSize = {r.right - r.left, r.bottom - r.top};
      return 0;
    }
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
