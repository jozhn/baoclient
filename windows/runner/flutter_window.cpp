#include "flutter_window.h"

#include <algorithm>
#include <optional>
#include <vector>
#include <commctrl.h>
#include <dwmapi.h>
#include <wincodec.h>
#include <wrl/client.h>
#include <cstring>
#include <windowsx.h>
#include <shellapi.h>
#include <mmsystem.h>
#include <wincred.h>
#include <winhttp.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {
// Acrylic, on the Windows 11 builds that have no backdrop attribute yet:
// the undocumented composition policy. The tint is the app's own dark, in
// the policy's AABBGGRR. Not [blurred], none.
void AskForAccentAcrylic(HWND window, bool blurred) {
  using SetWindowCompositionAttributePtr =
      BOOL(WINAPI*)(HWND, void*);
  struct AccentPolicy {
    int state;
    DWORD flags;
    DWORD color;
    DWORD animation;
  };
  struct CompositionAttribute {
    int attribute;
    void* data;
    SIZE_T size;
  };
  const HMODULE user32 = ::GetModuleHandleW(L"user32.dll");
  if (user32 == nullptr) {
    return;
  }
  const auto set_attribute = reinterpret_cast<SetWindowCompositionAttributePtr>(
      ::GetProcAddress(user32, "SetWindowCompositionAttribute"));
  if (set_attribute == nullptr) {
    return;
  }
  // ACCENT_ENABLE_ACRYLICBLURBEHIND, and the flag that tints it; or
  // ACCENT_DISABLED.
  AccentPolicy policy = blurred ? AccentPolicy{4, 2, 0xCC181818, 0}
                                : AccentPolicy{0, 0, 0, 0};
  CompositionAttribute data = {19, &policy, sizeof(policy)};
  set_attribute(window, &data);
}

void ApplyWindowBlur(HWND window, bool enabled) {
  const MARGINS margins = enabled ? MARGINS{-1, -1, -1, -1} : MARGINS{};
  DwmExtendFrameIntoClientArea(window, &margins);
  // DWMWA_SYSTEMBACKDROP_TYPE, available starting with Windows 11 22H2.
  const int backdrop = enabled ? 3 : 1;
  if (FAILED(DwmSetWindowAttribute(window, 38, &backdrop, sizeof(backdrop)))) {
    AskForAccentAcrylic(window, enabled);
  }
}

// BaoCode clipboard_images.cpp, PNG output for Copy reply as image.
using Microsoft::WRL::ComPtr;
constexpr LONGLONG kMaxImageBytes = 64 * 1024 * 1024;

ComPtr<IWICImagingFactory> ImagingFactory() {
  ComPtr<IWICImagingFactory> factory;
  ::CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                     IID_PPV_ARGS(&factory));
  return factory;
}

ComPtr<IWICBitmapFrameDecode> FrameFromBytes(
    IWICImagingFactory* factory, const std::vector<uint8_t>& bytes) {
  ComPtr<IWICStream> stream;
  if (factory == nullptr || bytes.empty() ||
      bytes.size() > static_cast<size_t>(kMaxImageBytes) ||
      FAILED(factory->CreateStream(&stream))) {
    return nullptr;
  }
  // The decoder reads under it, which is why the bytes are not const.
  auto* data = const_cast<BYTE*>(bytes.data());
  if (FAILED(stream->InitializeFromMemory(data,
                                          static_cast<DWORD>(bytes.size())))) {
    return nullptr;
  }
  ComPtr<IWICBitmapDecoder> decoder;
  if (FAILED(factory->CreateDecoderFromStream(stream.Get(), nullptr,
                                              WICDecodeMetadataCacheOnDemand,
                                              &decoder))) {
    return nullptr;
  }
  ComPtr<IWICBitmapFrameDecode> frame;
  if (FAILED(decoder->GetFrame(0, &frame))) {
    return nullptr;
  }
  return frame;
}


// |source| as a device-independent bitmap with alpha, what CF_DIBV5 holds:
// a BITMAPV5HEADER, then 32-bit BGRA rows, the bottom one first, as readers
// of the clipboard expect. Empty when it cannot be converted.
std::vector<uint8_t> DibV5From(IWICImagingFactory* factory,
                               IWICBitmapSource* source) {
  if (factory == nullptr) {
    return {};
  }
  ComPtr<IWICFormatConverter> converted;
  if (FAILED(factory->CreateFormatConverter(&converted)) ||
      FAILED(converted->Initialize(source, GUID_WICPixelFormat32bppBGRA,
                                    WICBitmapDitherTypeNone, nullptr, 0.0,
                                    WICBitmapPaletteTypeCustom))) {
    return {};
  }
  UINT width = 0;
  UINT height = 0;
  if (FAILED(converted->GetSize(&width, &height)) || width == 0 ||
      height == 0) {
    return {};
  }
  const UINT stride = width * 4;
  const ULONGLONG size = static_cast<ULONGLONG>(stride) * height;
  if (size > static_cast<ULONGLONG>(kMaxImageBytes)) {
    return {};
  }
  // Read top row first, as WIC gives them, then laid in bottom up.
  std::vector<uint8_t> rows(static_cast<size_t>(size));
  if (FAILED(converted->CopyPixels(nullptr, stride,
                                   static_cast<UINT>(size), rows.data()))) {
    return {};
  }

  std::vector<uint8_t> dib(sizeof(BITMAPV5HEADER) + rows.size());
  BITMAPV5HEADER header = {};
  header.bV5Size = sizeof(BITMAPV5HEADER);
  header.bV5Width = static_cast<LONG>(width);
  header.bV5Height = static_cast<LONG>(height);
  header.bV5Planes = 1;
  header.bV5BitCount = 32;
  header.bV5Compression = BI_BITFIELDS;
  header.bV5SizeImage = static_cast<DWORD>(size);
  header.bV5RedMask = 0x00FF0000;
  header.bV5GreenMask = 0x0000FF00;
  header.bV5BlueMask = 0x000000FF;
  header.bV5AlphaMask = 0xFF000000;
  header.bV5CSType = LCS_sRGB;
  header.bV5Intent = LCS_GM_IMAGES;
  std::memcpy(dib.data(), &header, sizeof(header));
  uint8_t* pixels = dib.data() + sizeof(header);
  for (UINT row = 0; row < height; row++) {
    std::memcpy(pixels + static_cast<size_t>(height - 1 - row) * stride,
                rows.data() + static_cast<size_t>(row) * stride, stride);
  }
  return dib;
}

// |bytes| in movable global memory, for SetClipboardData; null when there is
// no memory for them.
HGLOBAL GlobalFrom(const std::vector<uint8_t>& bytes) {
  HGLOBAL global = ::GlobalAlloc(GMEM_MOVEABLE, bytes.size());
  if (global == nullptr) {
    return nullptr;
  }
  void* data = ::GlobalLock(global);
  if (data == nullptr) {
    ::GlobalFree(global);
    return nullptr;
  }
  std::memcpy(data, bytes.data(), bytes.size());
  ::GlobalUnlock(global);
  return global;
}

// Puts |bytes| on the open clipboard as |format|; whether it took them (it
// owns them then).
bool SetClipboardBytes(UINT format, const std::vector<uint8_t>& bytes) {
  HGLOBAL global = GlobalFrom(bytes);
  if (global == nullptr) {
    return false;
  }
  if (::SetClipboardData(format, global) == nullptr) {
    ::GlobalFree(global);
    return false;
  }
  return true;
}

bool CopyReplyPng(HWND owner, const std::vector<uint8_t>& bytes) {
  ComPtr<IWICImagingFactory> factory = ImagingFactory();
  ComPtr<IWICBitmapFrameDecode> frame = FrameFromBytes(factory.Get(), bytes);
  if (frame == nullptr) {
    return false;
  }
  const std::vector<uint8_t> dib = DibV5From(factory.Get(), frame.Get());
  if (dib.empty()) {
    return false;
  }

  if (!::OpenClipboard(owner)) return false;
  const bool written = ::EmptyClipboard() && SetClipboardBytes(CF_DIBV5, dib);
  if (written) SetClipboardBytes(::RegisterClipboardFormatW(L"PNG"), bytes);
  ::CloseClipboard();
  return written;
}

std::wstring WideText(const std::string& text) {
  if (text.empty() || text.find('\0') != std::string::npos) return {};
  const int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                         text.c_str(), -1, nullptr, 0);
  if (!length) return {};
  std::wstring wide(length, L'\0');
  if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.c_str(), -1,
                           wide.data(), length)) return {};
  wide.pop_back();
  return wide;
}

template <typename T>
const T* Field(const flutter::EncodableMap* args, const char* key) {
  if (!args) return nullptr;
  const auto it = args->find(flutter::EncodableValue(key));
  return it == args->end() ? nullptr : std::get_if<T>(&it->second);
}

struct WavSound {
  std::wstring path;
  std::vector<uint8_t> bytes;
};

// The worker owns the buffer until synchronous playback returns. Neither
// the channel arguments nor the window need to outlive this callback.
void CALLBACK PlayWav(PTP_CALLBACK_INSTANCE, void* context) {
  std::unique_ptr<WavSound> sound(static_cast<WavSound*>(context));
  if (sound->bytes.empty()) {
    PlaySoundW(sound->path.c_str(), nullptr, SND_FILENAME | SND_SYNC | SND_NODEFAULT);
  } else {
    PlaySoundW(reinterpret_cast<LPCWSTR>(sound->bytes.data()), nullptr,
               SND_MEMORY | SND_SYNC | SND_NODEFAULT);
  }
}

bool IsWebUrl(const std::wstring& target) {
  if (target.find_first_of(L"\r\n\t \"\\") != std::wstring::npos) return false;
  URL_COMPONENTS url{};
  url.dwStructSize = sizeof(url);
  url.dwHostNameLength = static_cast<DWORD>(-1);
  return WinHttpCrackUrl(target.c_str(), 0, 0, &url) && url.dwHostNameLength > 0 &&
         (url.nScheme == INTERNET_SCHEME_HTTP || url.nScheme == INTERNET_SCHEME_HTTPS);
}

bool QueueWav(const flutter::EncodableMap* args) {
  auto sound = std::make_unique<WavSound>();
  if (const auto* bytes = Field<std::vector<uint8_t>>(args, "bytes")) {
    // SND_MEMORY has no length parameter. Check the bundled RIFF envelope.
    if (bytes->size() < 12 || std::memcmp(bytes->data(), "RIFF", 4) ||
        std::memcmp(bytes->data() + 8, "WAVE", 4)) return false;
    uint32_t size;
    std::memcpy(&size, bytes->data() + 4, sizeof(size));
    if (size < 4 || size > bytes->size() - 8) return false;
    sound->bytes = *bytes;
  } else if (const auto* path = Field<std::string>(args, "path")) {
    sound->path = WideText(*path);
    const auto length = sound->path.size();
    if (length < 5 || _wcsicmp(sound->path.c_str() + length - 4, L".wav"))
      return false;
  } else {
    return false;
  }
  auto* pending = sound.release();
  if (TrySubmitThreadpoolCallback(PlayWav, pending, nullptr)) return true;
  delete pending;
  return false;
}

constexpr char kAttentionChannel[] = "baocode/attention";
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

// Keep BaoCode's 8 x 6 silhouette, filled blue with white eyes for BaoClient.
HICON TrayIcon() {
  DWORD light = 0;
  DWORD bytes = sizeof(light);
  RegGetValueW(HKEY_CURRENT_USER,
               L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
               L"SystemUsesLightTheme", RRF_RT_REG_DWORD, nullptr, &light, &bytes);
  const DWORD blue = light ? 0xFF155EEAu : 0xFF2979EBu;
  const int size = std::max(8, GetSystemMetrics(SM_CXSMICON));
  const int cell = size / 8;
  const int left = (size - 8 * cell) / 2;
  const int top = (size - 6 * cell) / 2;
  BITMAPINFO bitmap{};
  bitmap.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bitmap.bmiHeader.biWidth = size;
  bitmap.bmiHeader.biHeight = -size;
  bitmap.bmiHeader.biPlanes = 1;
  bitmap.bmiHeader.biBitCount = 32;
  void* bits = nullptr;
  HBITMAP color = CreateDIBSection(nullptr, &bitmap, DIB_RGB_COLORS, &bits,
                                   nullptr, 0);
  if (!color) return nullptr;
  auto* pixels = static_cast<DWORD*>(bits);
  std::fill_n(pixels, size * size, 0u);
  const auto fill = [&](int x, int y, int width, int height, DWORD ink) {
    for (int row = 0; row < height; ++row) {
      std::fill_n(pixels + (top + y + row) * size + left + x, width, ink);
    }
  };
  fill(2 * cell, 0, 4 * cell, cell, blue);
  fill(cell, cell, 6 * cell, cell, blue);
  fill(0, 2 * cell, 8 * cell, 3 * cell, blue);
  fill(cell, 5 * cell, 6 * cell, cell, blue);
  for (int eye : {2, 5}) {
    fill(eye * cell, 3 * cell - cell / 2, cell, cell + cell / 2, 0xFFFFFFFFu);
  }
  const std::vector<WORD> mask((size + 15) / 16 * size, 0);
  ICONINFO info{};
  info.fIcon = TRUE;
  info.hbmColor = color;
  info.hbmMask = CreateBitmap(size, size, 1, 1, mask.data());
  HICON icon = CreateIconIndirect(&info);
  DeleteObject(info.hbmMask);
  DeleteObject(color);
  return icon;
}

NOTIFYICONDATAW TrayData(HWND hwnd) {
  NOTIFYICONDATAW data{};
  data.cbSize = sizeof(data);
  data.hWnd = hwnd;
  data.uID = kTrayId;
  return data;
}
}  // namespace

bool FlutterWindow::EnsureTray(HWND hwnd, bool refresh) {
  NOTIFYICONIDENTIFIER id{};
  id.cbSize = sizeof(id);
  id.hWnd = hwnd;
  id.uID = kTrayId;
  RECT rect{};
  const bool present = tray_added_ && SUCCEEDED(Shell_NotifyIconGetRect(&id, &rect));
  if (present && !refresh) return true;

  auto data = TrayData(hwnd);
  data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
  data.uCallbackMessage = kTrayMessage;
  data.hIcon = TrayIcon();
  if (!data.hIcon) return present;
  wcscpy_s(data.szTip, L"BaoClient");
  tray_added_ = (!present && Shell_NotifyIconW(NIM_ADD, &data)) ||
                Shell_NotifyIconW(NIM_MODIFY, &data);
  DestroyIcon(data.hIcon);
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
  flutter::MethodChannel<Value> attention(
      flutter_controller_->engine()->messenger(), kAttentionChannel,
      &flutter::StandardMethodCodec::GetInstance());
  attention.SetMethodCallHandler([this](const auto& call, auto result) {
    const auto* args = call.arguments()
        ? std::get_if<flutter::EncodableMap>(call.arguments()) : nullptr;
    const auto hwnd = GetHandle();
    if (call.method_name() == "notify") {
      const auto* id = Field<std::string>(args, "id");
      const auto* title = Field<std::string>(args, "title");
      const auto* body = Field<std::string>(args, "body");
      if (!id || !title || !body) {
        result->Error("invalid", "Expected notification id, title and body");
        return;
      }
      auto data = TrayData(hwnd);
      data.uFlags = NIF_INFO;
      data.dwInfoFlags = NIIF_USER | NIIF_LARGE_ICON | NIIF_NOSOUND |
                         NIIF_RESPECT_QUIET_TIME;
      data.hBalloonIcon = LoadIconW(GetModuleHandleW(nullptr),
                                   MAKEINTRESOURCEW(IDI_APP_ICON));
      wcsncpy_s(data.szInfoTitle, WideText(*title).c_str(), _TRUNCATE);
      const auto message = WideText(*body);
      wcsncpy_s(data.szInfo, message.empty() ? L" " : message.c_str(), _TRUNCATE);
      if (!EnsureTray(hwnd) || !Shell_NotifyIconW(NIM_MODIFY, &data)) {
        result->Error("notify", "Cannot show tray notification");
        return;
      }
      notified_id_ = *id;
    } else if (call.method_name() == "playSound") {
      if (!QueueWav(args)) {
        result->Error("sound", "Cannot queue WAV sound");
        return;
      }
    } else if (call.method_name() == "requestAttention") {
      FLASHWINFO flash{};
      flash.cbSize = sizeof(flash);
      flash.hwnd = hwnd;
      flash.dwFlags = FLASHW_TRAY | FLASHW_TIMERNOFG;
      FlashWindowEx(&flash);
    } else {
      result->NotImplemented();
      return;
    }
    result->Success();
  });
  flutter::MethodChannel<Value> buttons(
      flutter_controller_->engine()->messenger(), "baocode/window",
      &flutter::StandardMethodCodec::GetInstance());
  buttons.SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "setWindowBlur" && call.arguments()) {
      const auto* enabled = std::get_if<bool>(call.arguments());
      if (enabled) ApplyWindowBlur(GetHandle(), *enabled);
      result->Success();
      return;
    }
    if (call.method_name() == "writePasteboardImage" && call.arguments()) {
      const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
      const auto* bytes = args && args->count(Value("bytes"))
          ? std::get_if<std::vector<uint8_t>>(&args->at(Value("bytes")))
          : nullptr;
      result->Success(Value(bytes && args->count(Value("type")) &&
          std::get_if<std::string>(&args->at(Value("type"))) &&
          std::get<std::string>(args->at(Value("type"))) == "image/png" &&
          CopyReplyPng(GetHandle(), *bytes)));
      return;
    }
    if (call.method_name() == "open" && call.arguments()) {
      // Chat opens web URLs. Settings also opens the local download folder.
      // Never execute a file or pass a command line to the shell.
      const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
      const auto* text = Field<std::string>(args, "target");
      const auto target = text ? WideText(*text) : std::wstring();
      bool opened = false;
      if (!target.empty()) {
        const bool website = IsWebUrl(target);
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
    } else if (event == NIN_BALLOONUSERCLICK && flutter_controller_) {
      const auto id = notified_id_;
      RestoreClient(hwnd);
      using Value = flutter::EncodableValue;
      flutter::MethodChannel<Value> channel(
          flutter_controller_->engine()->messenger(), kAttentionChannel,
          &flutter::StandardMethodCodec::GetInstance());
      channel.InvokeMethod("open", std::make_unique<Value>(id));
    } else if (event == (tray_v4_ ? WM_CONTEXTMENU : WM_RBUTTONUP)) {
      ShowTrayMenu(hwnd);
    }
    return 0;
  }
  if (tray_added_ && !quitting_ &&
      (message == WM_DPICHANGED || message == WM_THEMECHANGED ||
       message == WM_SETTINGCHANGE)) {
    EnsureTray(hwnd, true);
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
