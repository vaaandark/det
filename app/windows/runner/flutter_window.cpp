#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include <cstdint>
#include <cstring>
#include <optional>
#include <string>
#include <vector>

#include "flutter/generated_plugin_registrant.h"
#include "utils.h"

namespace {

struct ClipboardGuard {
  explicit ClipboardGuard(HWND owner) : opened(OpenClipboard(owner) != 0) {}
  ~ClipboardGuard() {
    if (opened) {
      CloseClipboard();
    }
  }
  bool opened;
};

flutter::EncodableMap ReadClipboardAttachments(HWND owner) {
  flutter::EncodableMap result;
  ClipboardGuard guard(owner);
  if (!guard.opened) {
    return result;
  }

  // 1. Copied files from Explorer (CF_HDROP).
  if (IsClipboardFormatAvailable(CF_HDROP)) {
    HANDLE handle = GetClipboardData(CF_HDROP);
    if (handle != nullptr) {
      auto hdrop = static_cast<HDROP>(GlobalLock(handle));
      if (hdrop != nullptr) {
        UINT count = DragQueryFileW(hdrop, 0xFFFFFFFF, nullptr, 0);
        flutter::EncodableList files;
        for (UINT i = 0; i < count; ++i) {
          UINT len = DragQueryFileW(hdrop, i, nullptr, 0);
          if (len == 0) continue;
          std::wstring path(len + 1, L'\0');
          if (DragQueryFileW(hdrop, i, path.data(), len + 1) > 0) {
            std::string utf8 = Utf8FromUtf16(path.c_str());
            if (!utf8.empty()) {
              files.push_back(flutter::EncodableValue(std::move(utf8)));
            }
          }
        }
        GlobalUnlock(handle);
        if (!files.empty()) {
          result[flutter::EncodableValue("files")] =
              flutter::EncodableValue(std::move(files));
          return result;
        }
      }
    }
  }

  // 2. Native PNG format if placed on the clipboard directly.
  UINT png_format = RegisterClipboardFormatW(L"PNG");
  if (png_format != 0 && IsClipboardFormatAvailable(png_format)) {
    HANDLE handle = GetClipboardData(png_format);
    if (handle != nullptr) {
      SIZE_T size = GlobalSize(handle);
      const void* data = GlobalLock(handle);
      if (data != nullptr && size > 0) {
        std::vector<uint8_t> bytes(size);
        std::memcpy(bytes.data(), data, size);
        GlobalUnlock(handle);
        result[flutter::EncodableValue("image")] =
            flutter::EncodableValue(std::move(bytes));
        result[flutter::EncodableValue("mimeType")] =
            flutter::EncodableValue("image/png");
        return result;
      }
      if (data != nullptr) {
        GlobalUnlock(handle);
      }
    }
  }

  // 3. Standard DIB screenshot / bitmap -> wrap with BITMAPFILEHEADER as BMP.
  if (IsClipboardFormatAvailable(CF_DIB)) {
    HANDLE handle = GetClipboardData(CF_DIB);
    if (handle != nullptr) {
      SIZE_T dib_size = GlobalSize(handle);
      const void* data = GlobalLock(handle);
      if (data != nullptr && dib_size >= sizeof(BITMAPINFOHEADER)) {
        const auto* header = static_cast<const BITMAPINFOHEADER*>(data);
        DWORD color_bytes = 0;
        if (header->biBitCount <= 8) {
          DWORD colors =
              header->biClrUsed ? header->biClrUsed : (1u << header->biBitCount);
          color_bytes = colors * sizeof(RGBQUAD);
        } else if (header->biCompression == BI_BITFIELDS &&
                   header->biSize == sizeof(BITMAPINFOHEADER)) {
          color_bytes = 3 * sizeof(DWORD);
        }
        BITMAPFILEHEADER bfh = {};
        bfh.bfType = 0x4D42;  // 'BM'
        bfh.bfOffBits = sizeof(BITMAPFILEHEADER) + header->biSize + color_bytes;
        bfh.bfSize = static_cast<DWORD>(sizeof(BITMAPFILEHEADER) + dib_size);

        std::vector<uint8_t> bmp(sizeof(BITMAPFILEHEADER) + dib_size);
        std::memcpy(bmp.data(), &bfh, sizeof(BITMAPFILEHEADER));
        std::memcpy(bmp.data() + sizeof(BITMAPFILEHEADER), data, dib_size);
        GlobalUnlock(handle);

        result[flutter::EncodableValue("image")] =
            flutter::EncodableValue(std::move(bmp));
        result[flutter::EncodableValue("mimeType")] =
            flutter::EncodableValue("image/bmp");
        return result;
      }
      if (data != nullptr) {
        GlobalUnlock(handle);
      }
    }
  }

  return result;
}

std::string ReadRegistryString(HKEY key, const wchar_t* value_name) {
  DWORD type = 0;
  DWORD byte_size = 0;
  LONG status = RegQueryValueExW(key, value_name, nullptr, &type, nullptr,
                                 &byte_size);
  if (status != ERROR_SUCCESS || (type != REG_SZ && type != REG_EXPAND_SZ) ||
      byte_size == 0) {
    return {};
  }
  std::wstring buffer(byte_size / sizeof(wchar_t) + 1, L'\0');
  status = RegQueryValueExW(key, value_name, nullptr, &type,
                            reinterpret_cast<LPBYTE>(buffer.data()),
                            &byte_size);
  if (status != ERROR_SUCCESS) {
    return {};
  }
  return Utf8FromUtf16(buffer.c_str());
}

flutter::EncodableMap ReadWindowsSystemProxy() {
  flutter::EncodableMap result;
  result[flutter::EncodableValue("enabled")] = flutter::EncodableValue(false);
  result[flutter::EncodableValue("server")] = flutter::EncodableValue("");
  result[flutter::EncodableValue("bypass")] = flutter::EncodableValue("");

  HKEY key = nullptr;
  const wchar_t* subkey =
      L"Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings";
  if (RegOpenKeyExW(HKEY_CURRENT_USER, subkey, 0, KEY_READ, &key) !=
      ERROR_SUCCESS) {
    return result;
  }

  DWORD enabled = 0;
  DWORD enabled_size = sizeof(enabled);
  DWORD type = 0;
  if (RegQueryValueExW(key, L"ProxyEnable", nullptr, &type,
                       reinterpret_cast<LPBYTE>(&enabled),
                       &enabled_size) == ERROR_SUCCESS &&
      type == REG_DWORD && enabled != 0) {
    result[flutter::EncodableValue("enabled")] = flutter::EncodableValue(true);
    result[flutter::EncodableValue("server")] =
        flutter::EncodableValue(ReadRegistryString(key, L"ProxyServer"));
    result[flutter::EncodableValue("bypass")] =
        flutter::EncodableValue(ReadRegistryString(key, L"ProxyOverride"));
  }

  RegCloseKey(key);
  return result;
}

void ApplyWindowsDarkTitleBar(HWND hwnd, bool dark) {
  if (hwnd == nullptr) return;
  using DwmSetWindowAttributeFn =
      HRESULT(WINAPI*)(HWND, DWORD, LPCVOID, DWORD);
  HMODULE dwmapi = GetModuleHandleW(L"dwmapi.dll");
  if (dwmapi == nullptr) {
    dwmapi = LoadLibraryW(L"dwmapi.dll");
  }
  if (dwmapi == nullptr) return;
  auto fn = reinterpret_cast<DwmSetWindowAttributeFn>(
      GetProcAddress(dwmapi, "DwmSetWindowAttribute"));
  if (fn == nullptr) return;
  BOOL value = dark ? TRUE : FALSE;
  constexpr DWORD kDwmwaUseImmersiveDarkMode = 20;
  constexpr DWORD kDwmwaUseImmersiveDarkModeLegacy = 19;
  if (FAILED(fn(hwnd, kDwmwaUseImmersiveDarkMode, &value, sizeof(value)))) {
    fn(hwnd, kDwmwaUseImmersiveDarkModeLegacy, &value, sizeof(value));
  }
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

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
  RegisterClipboardChannel();
  RegisterDesktopPlatformChannel();
  DragAcceptFiles(GetHandle(), TRUE);
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::RegisterClipboardChannel() {
  clipboard_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "top.vaaandark.det/clipboard",
          &flutter::StandardMethodCodec::GetInstance());
  HWND owner = GetHandle();
  clipboard_channel_->SetMethodCallHandler(
      [owner](const flutter::MethodCall<flutter::EncodableValue>& call,
              std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                  result) {
        if (call.method_name() == "readAttachments") {
          result->Success(
              flutter::EncodableValue(ReadClipboardAttachments(owner)));
        } else {
          result->NotImplemented();
        }
      });
}

void FlutterWindow::RegisterDesktopPlatformChannel() {
  desktop_platform_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "top.vaaandark.det/desktop_platform",
          &flutter::StandardMethodCodec::GetInstance());
  HWND owner = GetHandle();
  desktop_platform_channel_->SetMethodCallHandler(
      [this, owner](
          const flutter::MethodCall<flutter::EncodableValue>& call,
          std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
              result) {
        if (call.method_name() == "getSystemProxy") {
          result->Success(flutter::EncodableValue(ReadWindowsSystemProxy()));
        } else if (call.method_name() == "setDarkTitleBar") {
          bool dark = false;
          if (const auto* args =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto it = args->find(flutter::EncodableValue("dark"));
            if (it != args->end()) {
              if (const auto* val = std::get_if<bool>(&it->second)) {
                dark = *val;
              }
            }
          }
          SetDarkTitleBarOverride(dark);
          ApplyWindowsDarkTitleBar(owner, dark);
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
}

void FlutterWindow::OnDestroy() {
  desktop_platform_channel_ = nullptr;
  clipboard_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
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
    case WM_DROPFILES: {
      HDROP hdrop = reinterpret_cast<HDROP>(wparam);
      UINT count = DragQueryFileW(hdrop, 0xFFFFFFFF, nullptr, 0);
      flutter::EncodableList files;
      for (UINT i = 0; i < count; ++i) {
        UINT len = DragQueryFileW(hdrop, i, nullptr, 0);
        if (len == 0) continue;
        std::wstring path(len + 1, L'\0');
        if (DragQueryFileW(hdrop, i, path.data(), len + 1) > 0) {
          std::string utf8 = Utf8FromUtf16(path.c_str());
          if (!utf8.empty()) {
            files.push_back(flutter::EncodableValue(std::move(utf8)));
          }
        }
      }
      DragFinish(hdrop);
      if (!files.empty() && clipboard_channel_) {
        clipboard_channel_->InvokeMethod(
            "onDropFiles",
            std::make_unique<flutter::EncodableValue>(std::move(files)));
      }
      return 0;
    }
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
