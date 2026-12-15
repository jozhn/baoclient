#include "flutter_window.h"

#include <optional>
#include <commctrl.h>
#include <windowsx.h>
#include <shellapi.h>
#include <wincred.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {
constexpr UINT kTrayMessage = WM_APP + 41;
constexpr UINT kTrayId = 1;
constexpr UINT_PTR kTrayCheck = 0xBA01;
constexpr UINT kShow = 1;
constexpr UINT kExit = 2;

// The Flutter child paints the whole header, including its resize strip.
// Let Windows handle the top edge and corners in the parent window.
LRESULT FrameHit(HWND window, LPARAM position, const RECT& caption) {
  if (IsIconic(window)) return HTNOWHERE;
  POINT point{GET_X_LPARAM(position), GET_Y_LPARAM(position)};
  RECT client{};
  if (!ScreenToClient(window, &point) || !GetClientRect(window, &client))
    return HTNOWHERE;
  const int edge = MulDiv(5, GetDpiForWindow(window), 96);
  if (!PtInRect(&client, point)) return HTNOWHERE;
  if (!IsZoomed(window) && point.y < edge) {
    if (point.x < edge) return HTTOPLEFT;
    if (point.x >= client.right - edge) return HTTOPRIGHT;
    return HTTOP;
  }
  // Leave the screen controls and the remote texture to Flutter.
  return PtInRect(&caption, point) ? HTCAPTION : HTNOWHERE;
}

LRESULT CALLBACK ViewProc(HWND view, UINT message, WPARAM wp, LPARAM lp,
                          UINT_PTR id, DWORD_PTR data) {
  if (message == WM_NCHITTEST &&
      FrameHit(GetParent(view), lp, *reinterpret_cast<const RECT*>(data)) != HTNOWHERE)
    return HTTRANSPARENT;
  if (message == WM_NCDESTROY) RemoveWindowSubclass(view, ViewProc, id);
  return DefSubclassProc(view, message, wp, lp);
}

void RestoreClient(HWND hwnd) {
  ShowWindow(hwnd, IsIconic(hwnd) ? SW_RESTORE : SW_SHOW);
  SetForegroundWindow(hwnd);
}

NOTIFYICONDATAW TrayData(HWND hwnd) {
  NOTIFYICONDATAW data{};
  data.cbSize = sizeof(data);
  data.hWnd = hwnd;
  data.uID = kTrayId;
  return data;
}
}  // namespace

bool FlutterWindow::EnsureTray(HWND hwnd) {
  NOTIFYICONIDENTIFIER id{};
  id.cbSize = sizeof(id);
  id.hWnd = hwnd;
  id.uID = kTrayId;
  RECT rect{};
  if (tray_added_ && SUCCEEDED(Shell_NotifyIconGetRect(&id, &rect))) return true;

  auto data = TrayData(hwnd);
  data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
  data.uCallbackMessage = kTrayMessage;
  data.hIcon = LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  wcscpy_s(data.szTip, L"BaoClient");
  tray_added_ = Shell_NotifyIconW(NIM_ADD, &data) ||
                Shell_NotifyIconW(NIM_MODIFY, &data);
  if (tray_added_) {
    data.uVersion = NOTIFYICON_VERSION_4;
    tray_v4_ = Shell_NotifyIconW(NIM_SETVERSION, &data) != FALSE;
  }
  return tray_added_;
}

void FlutterWindow::ShowTrayMenu(HWND hwnd) {
  HMENU menu = CreatePopupMenu();
  if (!menu) return;
  AppendMenuW(menu, MF_STRING, kShow, L"\u663e\u793a");
  AppendMenuW(menu, MF_STRING, kExit, L"\u9000\u51fa");
  SetMenuDefaultItem(menu, kShow, FALSE);
  POINT point{};
  GetCursorPos(&point);
  SetForegroundWindow(hwnd);
  const auto action = TrackPopupMenuEx(menu, TPM_RETURNCMD | TPM_NONOTIFY |
      TPM_RIGHTBUTTON | TPM_RIGHTALIGN, point.x, point.y, hwnd, nullptr);
  DestroyMenu(menu);
  PostMessageW(hwnd, WM_NULL, 0, 0);
  if (action == kShow) RestoreClient(hwnd);
  if (action == kExit) {
    quitting_ = true;
    PostMessageW(hwnd, WM_CLOSE, 0, 0);
  }
}

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  SetWindowPos(GetHandle(), nullptr, 0, 0, 0, 0,
               SWP_FRAMECHANGED | SWP_NOACTIVATE | SWP_NOMOVE |
                   SWP_NOSIZE | SWP_NOZORDER);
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
  using Value = flutter::EncodableValue;
  flutter::MethodChannel<Value> buttons(
      flutter_controller_->engine()->messenger(), "baocode/window",
      &flutter::StandardMethodCodec::GetInstance());
  buttons.SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "open" && call.arguments()) {
      // Settings opens the project website or an existing download folder.
      // Never execute the installer or accept a command line here.
      const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
      const auto* text = args && args->count(Value("target"))
                             ? std::get_if<std::string>(&args->at(Value("target")))
                             : nullptr;
      const int length = text ? MultiByteToWideChar(
          CP_UTF8, MB_ERR_INVALID_CHARS, text->c_str(), -1, nullptr, 0) : 0;
      bool opened = false;
      if (length > 1) {
        std::wstring target(length, L'\0');
        MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text->c_str(),
                            -1, target.data(), length);
        target.pop_back();
        const std::wstring repo = L"https://github.com/jozhn/baoclient";
        const bool website = target == repo || target.rfind(repo + L"/", 0) == 0;
        const DWORD attrs = !website && target.size() > 3 && target[1] == L':'
                                ? GetFileAttributesW(target.c_str())
                                : INVALID_FILE_ATTRIBUTES;
        if (website || (attrs != INVALID_FILE_ATTRIBUTES &&
                        (attrs & FILE_ATTRIBUTE_DIRECTORY))) {
          opened = reinterpret_cast<INT_PTR>(ShellExecuteW(
              GetHandle(), L"open", target.c_str(), nullptr, nullptr, SW_SHOWNORMAL)) > 32;
        }
      }
      result->Success(Value(opened));
      return;
    }
    if (call.method_name() == "screenCaption" && call.arguments()) {
      // Flutter reports physical client pixels, recalculated on resize and DPI changes.
      const auto* r = std::get_if<std::vector<int32_t>>(call.arguments());
      if (!r || r->size() != 4) {
        result->Error("invalid", "Expected a caption rectangle");
        return;
      }
      screen_caption_ = {(*r)[0], (*r)[1], (*r)[2], (*r)[3]};
      result->Success();
      return;
    }
    if (call.method_name() != "windowCommand" || !call.arguments()) {
      result->NotImplemented();
      return;
    }
    const auto* command = std::get_if<std::string>(call.arguments());
    const auto hwnd = GetHandle();
    if (!command) {
      result->NotImplemented();
      return;
    }
    if (*command == "move") {
      ReleaseCapture();
      PostMessage(hwnd, WM_NCLBUTTONDOWN, HTCAPTION, GetMessagePos());
    } else if (command->size() == 7 && command->compare(0, 6, "resize") == 0 &&
               command->back() >= '1' && command->back() <= '8' && !IsZoomed(hwnd)) {
      ReleaseCapture();
      PostMessage(hwnd, WM_SYSCOMMAND, SC_SIZE + (command->back() - '0'),
                  GetMessagePos());
    } else if (*command == "minimize") {
      PostMessage(hwnd, WM_SYSCOMMAND, SC_MINIMIZE, 0);
    } else if (*command == "maximize") {
      PostMessage(hwnd, WM_SYSCOMMAND, IsZoomed(hwnd) ? SC_RESTORE : SC_MAXIMIZE, 0);
    } else if (*command == "close") {
      PostMessage(hwnd, WM_CLOSE, 0, 0);
    } else if (*command == "quit") {
      quitting_ = true;
      PostMessage(hwnd, WM_CLOSE, 0, 0);
    }
    result->Success();
  });
  flutter::MethodChannel<Value> vault(
      flutter_controller_->engine()->messenger(), "baoclient/windows",
      &flutter::StandardMethodCodec::GetInstance());
  vault.SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "frameDark" && call.arguments()) {
      SetFrameDark(std::get<bool>(*call.arguments()));
      result->Success();
      return;
    }
    if (call.method_name() == "pin" && call.arguments()) {
      const bool top = std::get<bool>(*call.arguments());
      const bool ok = SetWindowPos(GetHandle(), top ? HWND_TOPMOST : HWND_NOTOPMOST,
                                   0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE |
                                   SWP_NOACTIVATE) != FALSE;
      result->Success(Value(ok));
      return;
    }
    if (call.method_name() != "identity") {
      result->NotImplemented();
      return;
    }
    wchar_t target[] = L"baoclient/link-v2";
    PCREDENTIALW saved = nullptr;
    if (CredReadW(target, CRED_TYPE_GENERIC, 0, &saved)) {
      auto start = saved->CredentialBlob;
      result->Success(Value(std::vector<uint8_t>(start, start + saved->CredentialBlobSize)));
      CredFree(saved);
      return;
    }
    auto bytes = std::get_if<std::vector<uint8_t>>(call.arguments());
    if (GetLastError() != ERROR_NOT_FOUND || !bytes || bytes->size() != 32) {
      result->Error("read", "Cannot read baoclient identity");
      return;
    }
    CREDENTIALW entry{};
    entry.Type = CRED_TYPE_GENERIC;
    entry.TargetName = target;
    entry.CredentialBlobSize = 32;
    entry.CredentialBlob = const_cast<BYTE*>(bytes->data());
    entry.Persist = CRED_PERSIST_LOCAL_MACHINE;
    if (CredWriteW(&entry, 0)) {
      result->Success(Value(*bytes));
    } else {
      result->Error("write", "Cannot store baoclient identity");
    }
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  SetWindowSubclass(flutter_controller_->view()->GetNativeWindow(), ViewProc, 1,
                    reinterpret_cast<DWORD_PTR>(&screen_caption_));
  EnsureTray(GetHandle());
  SetTimer(GetHandle(), kTrayCheck, 15000, nullptr);

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == kTrayMessage) {
    const auto event = LOWORD(lparam);
    // With version 4 Explorer can send mouse events as well as the
    // semantic notification for the same click. Handle only one family.
    if (tray_v4_ ? (event == NIN_SELECT || event == NIN_KEYSELECT)
                 : event == WM_LBUTTONUP) {
      RestoreClient(hwnd);
    } else if (event == (tray_v4_ ? WM_CONTEXTMENU : WM_RBUTTONUP)) {
      ShowTrayMenu(hwnd);
    }
    return 0;
  }
  if ((taskbar_created_ && message == taskbar_created_) ||
      (message == WM_TIMER && wparam == kTrayCheck)) {
    if (message == taskbar_created_) tray_added_ = false;
    if (!quitting_) EnsureTray(hwnd);
    return 0;
  }
  if (message == WM_CLOSE && !quitting_) {
    // Keep a taskbar restore path if Explorer cannot accept a tray icon.
    ShowWindow(hwnd, EnsureTray(hwnd) ? SW_HIDE : SW_MINIMIZE);
    return 0;
  }
  if (message == WM_DESTROY) {
    KillTimer(hwnd, kTrayCheck);
    auto data = TrayData(hwnd);
    Shell_NotifyIconW(NIM_DELETE, &data);
    tray_added_ = false;
  }
  if (message == WM_NCHITTEST) {
    const LRESULT edge = FrameHit(hwnd, lparam, screen_caption_);
    if (edge != HTNOWHERE) return edge;
  }
  if (message == WM_NCLBUTTONDBLCLK && wparam == HTCAPTION) {
    PostMessageW(hwnd, WM_SYSCOMMAND, IsZoomed(hwnd) ? SC_RESTORE : SC_MAXIMIZE, 0);
    return 0;
  }
  // Retain the OS resize borders, with the caption inside the Flutter view.
  if (message == WM_NCCALCSIZE) {
    // Windows sends a plain RECT at creation, NCCALCSIZE_PARAMS on resize.
    RECT* rect = wparam ? &reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam)->rgrc[0]
                        : reinterpret_cast<RECT*>(lparam);
    if (IsIconic(hwnd)) {
      rect->right = rect->left;
      rect->bottom = rect->top;
      return 0;
    }
    if (IsZoomed(hwnd)) {
      MONITORINFO info{};
      info.cbSize = sizeof(info);
      if (GetMonitorInfo(MonitorFromRect(rect, MONITOR_DEFAULTTONEAREST), &info))
        *rect = info.rcWork;
      return 0;
    }
    const LONG top = rect->top;
    DefWindowProc(hwnd, message, wparam, lparam);
    rect->top = top;
    return 0;
  }
  if (message == WM_GETMINMAXINFO) {
    auto* limits = reinterpret_cast<MINMAXINFO*>(lparam);
    limits->ptMinTrackSize = {MulDiv(520, GetDpiForWindow(hwnd), 96),
                              MulDiv(450, GetDpiForWindow(hwnd), 96)};
    return 0;
  }
  if (message == WM_SIZE && flutter_controller_ && wparam != SIZE_MINIMIZED) {
    using Value = flutter::EncodableValue;
    flutter::MethodChannel<Value> channel(
        flutter_controller_->engine()->messenger(), "baocode/window",
        &flutter::StandardMethodCodec::GetInstance());
    channel.InvokeMethod("maximized", std::make_unique<Value>(wparam == SIZE_MAXIMIZED));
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
