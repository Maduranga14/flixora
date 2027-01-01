# Patches flutter_inappwebview_windows 0.6.0 at CMake configure time:
# 1. UserContentController (user_content_controller.cpp):
#    Uses WebView2's native ICoreWebView2::AddScriptToExecuteOnDocumentCreated /
#    RemoveScriptToExecuteOnDocumentCreated for ContentWorld::page() scripts so
#    they execute in cross-origin OOPIF iframes (still gated by JS allowedOrigins).
# 2. InAppWebViewManager + InAppWebView (in_app_webview_manager.cpp,
#    in_app_webview.cpp):
#    Registers ICoreWebView2::add_FrameNavigationStarting so nested cross-origin
#    OOPIF iframe navigations are synchronously checked against Flixora's
#    exact EmbedOriginPolicy (allowSubframeHttps + allowedSubframeOrigins)
#    without blocking the WebView2 UI thread.

set(_inapp_win_dir
  "${CMAKE_CURRENT_SOURCE_DIR}/flutter/ephemeral/.plugin_symlinks/flutter_inappwebview_windows/windows"
)

# --- 1. Patch user_content_controller.cpp ---
set(_ucc_orig "${_inapp_win_dir}/in_app_webview/user_content_controller.cpp")
set(_ucc_patched "${CMAKE_CURRENT_BINARY_DIR}/flixora_patched_user_content_controller.cpp")

if(NOT EXISTS "${_ucc_orig}")
  message(FATAL_ERROR "Expected flutter_inappwebview_windows source not found: ${_ucc_orig}")
endif()

file(READ "${_ucc_orig}" _ucc_src)

set(_add_anchor
  "    auto hr = webView_->webView->CallDevToolsProtocolMethod(L\"Page.addScriptToEvaluateOnNewDocument\""
)
set(_rem_anchor
  "    auto hr = webView_->webView->CallDevToolsProtocolMethod(L\"Page.removeScriptToEvaluateOnNewDocument\""
)

string(FIND "${_ucc_src}" "${_add_anchor}" _add_pos)
string(FIND "${_ucc_src}" "${_rem_anchor}" _rem_pos)

if(_add_pos EQUAL -1 OR _rem_pos EQUAL -1)
  message(FATAL_ERROR
    "flutter_inappwebview_windows user_content_controller.cpp does not match expected Page.addScriptToEvaluateOnNewDocument anchors."
  )
endif()

set(_add_replacement [=[
    if (!userScript->contentWorld || ContentWorld::isPage(userScript->contentWorld)) {
      auto hr = webView_->webView->AddScriptToExecuteOnDocumentCreated(
        utf8_to_wide(source).c_str(),
        Callback<ICoreWebView2AddScriptToExecuteOnDocumentCreatedCompletedHandler>(
          [userScript, completionHandler](HRESULT errorCode, LPCWSTR id) -> HRESULT
          {
            if (succeededOrLog(errorCode) && id != nullptr) {
              userScript->id = wide_to_utf8(id);
            }
            if (completionHandler) {
              completionHandler(userScript->id);
            }
            return S_OK;
          }
        ).Get());
      if (failedAndLog(hr) && completionHandler) {
        completionHandler(userScript->id);
      }
      return;
    }

]=])
string(APPEND _add_replacement "${_add_anchor}")

set(_rem_replacement [=[
    if (!userScript->contentWorld || ContentWorld::isPage(userScript->contentWorld)) {
      if (!userScript->id.empty()) {
        failedLog(webView_->webView->RemoveScriptToExecuteOnDocumentCreated(
          utf8_to_wide(userScript->id).c_str()));
      }
      if (completionHandler) {
        completionHandler();
      }
      return;
    }

]=])
string(APPEND _rem_replacement "${_rem_anchor}")

string(REPLACE "${_add_anchor}" "${_add_replacement}" _ucc_out "${_ucc_src}")
string(REPLACE "${_rem_anchor}" "${_rem_replacement}" _ucc_out "${_ucc_out}")
file(WRITE "${_ucc_patched}" "${_ucc_out}")

# --- 2. Patch in_app_webview_manager.cpp ---
set(_mgr_orig "${_inapp_win_dir}/in_app_webview/in_app_webview_manager.cpp")
set(_mgr_patched "${CMAKE_CURRENT_BINARY_DIR}/flixora_patched_in_app_webview_manager.cpp")

if(NOT EXISTS "${_mgr_orig}")
  message(FATAL_ERROR "Expected flutter_inappwebview_windows source not found: ${_mgr_orig}")
endif()

file(READ "${_mgr_orig}" _mgr_src)

set(_mgr_inc_anchor "#include \"in_app_webview_manager.h\"")
set(_mgr_cmd_anchor "    else if (string_equals(methodName, \"disposeKeepAlive\")) {")

string(FIND "${_mgr_src}" "${_mgr_inc_anchor}" _mgr_inc_pos)
string(FIND "${_mgr_src}" "${_mgr_cmd_anchor}" _mgr_cmd_pos)

if(_mgr_inc_pos EQUAL -1 OR _mgr_cmd_pos EQUAL -1)
  message(FATAL_ERROR
    "flutter_inappwebview_windows in_app_webview_manager.cpp does not match expected anchors."
  )
endif()

set(_mgr_inc_replacement [=[
#include "in_app_webview_manager.h"
#include <algorithm>
#include <cctype>
#include <set>

namespace {
  bool g_flixoraAllowSubframeHttps = false;
  std::set<std::string> g_flixoraAllowedSubframeOrigins;

  std::string flixoraToLowerAscii(std::string s) {
    std::transform(s.begin(), s.end(), s.begin(), [](unsigned char c) {
      return static_cast<char>(std::tolower(c));
    });
    return s;
  }
}

namespace flutter_inappwebview_plugin {
#ifdef _DEBUG
  std::string FlixoraSafeOriginForLog(const std::string& rawUri) {
    if (rawUri.empty()) return "<empty>";
    std::string lower = flixoraToLowerAscii(rawUri);
    auto colonPos = lower.find(':');
    if (colonPos == std::string::npos) return "<invalid>";
    std::string scheme = lower.substr(0, colonPos);
    if (scheme == "about") {
      auto q = lower.find_first_of("?#");
      return (q == std::string::npos) ? lower : lower.substr(0, q);
    }
    if (scheme != "http" && scheme != "https") {
      return scheme + ":";
    }
    if (lower.rfind(scheme + "://", 0) != 0) return scheme + ":";
    std::string rest = lower.substr(scheme.size() + 3);
    auto slashPos = rest.find_first_of("/?#");
    std::string authority = (slashPos == std::string::npos) ? rest : rest.substr(0, slashPos);
    auto atPos = authority.rfind('@');
    if (atPos != std::string::npos) {
      authority = authority.substr(atPos + 1);
    }
    return scheme + "://" + authority;
  }
#endif

  bool FlixoraIsAllowedSubframeUri(const std::string& rawUri) {
    if (rawUri.empty()) return false;
    std::string lower = flixoraToLowerAscii(rawUri);
    if (lower == "about:blank") return true;
    if (!g_flixoraAllowSubframeHttps) return false;
    if (lower.rfind("https://", 0) != 0) return false;

    std::string rest = lower.substr(8);
    auto slashPos = rest.find_first_of("/?#");
    std::string authority = (slashPos == std::string::npos) ? rest : rest.substr(0, slashPos);
    if (authority.empty() || authority.find('@') != std::string::npos) return false;

    std::string host = authority;
    std::string port;
    if (!authority.empty() && authority.front() == '[') {
      auto closeBracket = authority.find(']');
      if (closeBracket == std::string::npos) return false;
      host = authority.substr(0, closeBracket + 1);
      if (closeBracket + 1 < authority.size()) {
        if (authority[closeBracket + 1] != ':') return false;
        port = authority.substr(closeBracket + 2);
      }
    } else {
      auto colonPos = authority.find(':');
      if (colonPos != std::string::npos) {
        host = authority.substr(0, colonPos);
        port = authority.substr(colonPos + 1);
      }
    }
    if (host.empty()) return false;
    std::string normalized = "https://" + host;
    if (!port.empty() && port != "443") {
      normalized += ":" + port;
    }
    return g_flixoraAllowedSubframeOrigins.find(normalized) != g_flixoraAllowedSubframeOrigins.end();
  }

  bool FlixoraCheckSubframeUriWithDiag(const std::string& rawUri) {
    if (FlixoraIsAllowedSubframeUri(rawUri)) {
      return true;
    }
#ifdef _DEBUG
    debugLog("[FLIXORA_SUBFRAME_BLOCKED] " + FlixoraSafeOriginForLog(rawUri));
#endif
    return false;
  }
}
]=])

set(_mgr_cmd_replacement [=[
    else if (string_equals(methodName, "flixoraSetSubframePolicy")) {
      if (arguments) {
        g_flixoraAllowSubframeHttps = get_fl_map_value<bool>(*arguments, "allowSubframeHttps", false);
        g_flixoraAllowedSubframeOrigins.clear();
        auto originsOpt = get_optional_fl_map_value<flutter::EncodableList>(*arguments, "allowedSubframeOrigins");
        if (originsOpt.has_value()) {
          for (const auto& item : originsOpt.value()) {
            if (std::holds_alternative<std::string>(item)) {
              g_flixoraAllowedSubframeOrigins.insert(flixoraToLowerAscii(std::get<std::string>(item)));
            }
          }
        }
      } else {
        g_flixoraAllowSubframeHttps = false;
        g_flixoraAllowedSubframeOrigins.clear();
      }
      result->Success();
    }
    else if (string_equals(methodName, "disposeKeepAlive")) {]=])

string(REPLACE "${_mgr_inc_anchor}" "${_mgr_inc_replacement}" _mgr_out "${_mgr_src}")
string(REPLACE "${_mgr_cmd_anchor}" "${_mgr_cmd_replacement}" _mgr_out "${_mgr_out}")
file(WRITE "${_mgr_patched}" "${_mgr_out}")

# --- 3. Patch in_app_webview.cpp ---
set(_wv_orig "${_inapp_win_dir}/in_app_webview/in_app_webview.cpp")
set(_wv_patched "${CMAKE_CURRENT_BINARY_DIR}/flixora_patched_in_app_webview.cpp")

if(NOT EXISTS "${_wv_orig}")
  message(FATAL_ERROR "Expected flutter_inappwebview_windows source not found: ${_wv_orig}")
endif()

file(READ "${_wv_orig}" _wv_src)

set(_wv_inc_anchor "#include \"in_app_webview.h\"")
set(_wv_nav_anchor "    failedLog(webView->add_ContentLoading(")

string(FIND "${_wv_src}" "${_wv_inc_anchor}" _wv_inc_pos)
string(FIND "${_wv_src}" "${_wv_nav_anchor}" _wv_nav_pos)

if(_wv_inc_pos EQUAL -1 OR _wv_nav_pos EQUAL -1)
  message(FATAL_ERROR
    "flutter_inappwebview_windows in_app_webview.cpp does not match expected FrameNavigationStarting anchors."
  )
endif()

set(_wv_inc_replacement [=[
#include "in_app_webview.h"

namespace flutter_inappwebview_plugin {
  bool FlixoraCheckSubframeUriWithDiag(const std::string& rawUri);
}
]=])

set(_wv_nav_replacement [=[
    failedLog(webView->add_FrameNavigationStarting(
      Callback<ICoreWebView2NavigationStartingEventHandler>(
        [this](ICoreWebView2* sender, ICoreWebView2NavigationStartingEventArgs* args)
        {
          if (!settings || !settings->useShouldOverrideUrlLoading) {
            return S_OK;
          }
          wil::unique_cotaskmem_string uri = nullptr;
          if (FAILED(args->get_Uri(&uri)) || uri.get() == nullptr) {
            args->put_Cancel(TRUE);
            return S_OK;
          }
          std::string url = wide_to_utf8(uri.get());
          if (!FlixoraCheckSubframeUriWithDiag(url)) {
            args->put_Cancel(TRUE);
          }
          return S_OK;
        }
      ).Get(), nullptr));

    failedLog(webView->add_ContentLoading(]=])

string(REPLACE "${_wv_inc_anchor}" "${_wv_inc_replacement}" _wv_out "${_wv_src}")
string(REPLACE "${_wv_nav_anchor}" "${_wv_nav_replacement}" _wv_out "${_wv_out}")
file(WRITE "${_wv_patched}" "${_wv_out}")

# --- Replace plugin sources cleanly ---
get_target_property(_inapp_sources flutter_inappwebview_windows_plugin SOURCES)
set(_new_inapp_sources)
set(_replaced_ucc FALSE)
set(_replaced_mgr FALSE)
set(_replaced_wv FALSE)
foreach(_src IN LISTS _inapp_sources)
  if(_src MATCHES "in_app_webview/user_content_controller\\.cpp$")
    list(APPEND _new_inapp_sources "${_ucc_patched}")
    set(_replaced_ucc TRUE)
  elseif(_src MATCHES "in_app_webview/in_app_webview_manager\\.cpp$")
    list(APPEND _new_inapp_sources "${_mgr_patched}")
    set(_replaced_mgr TRUE)
  elseif(_src MATCHES "in_app_webview/in_app_webview\\.cpp$")
    list(APPEND _new_inapp_sources "${_wv_patched}")
    set(_replaced_wv TRUE)
  else()
    list(APPEND _new_inapp_sources "${_src}")
  endif()
endforeach()

if(NOT _replaced_ucc OR NOT _replaced_mgr OR NOT _replaced_wv)
  message(FATAL_ERROR "Failed to replace one or more flutter_inappwebview_windows_plugin SOURCES.")
endif()

set_target_properties(flutter_inappwebview_windows_plugin PROPERTIES
  SOURCES "${_new_inapp_sources}"
)
target_include_directories(flutter_inappwebview_windows_plugin PRIVATE
  "${_inapp_win_dir}"
  "${_inapp_win_dir}/in_app_webview"
)
