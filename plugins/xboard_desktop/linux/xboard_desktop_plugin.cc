#include "include/xboard_desktop/xboard_desktop_plugin.h"

#include <gtk/gtk.h>

#include <cstdint>

struct _XboardDesktopPlugin {
  GObject parent_instance;
  GWeakRef view;
};

G_DEFINE_TYPE(XboardDesktopPlugin, xboard_desktop_plugin, G_TYPE_OBJECT)

namespace {

// Resolve the registering view's own toplevel at call time. At startup the
// window can still be hidden; the active window may belong to another view.
GtkWindow* RefMainWindow(XboardDesktopPlugin* self) {
  g_autoptr(FlView) view = FL_VIEW(g_weak_ref_get(&self->view));
  if (view == nullptr || gtk_widget_in_destruction(GTK_WIDGET(view))) {
    return nullptr;
  }
  GtkWidget* root = gtk_widget_get_toplevel(GTK_WIDGET(view));
  if (!GTK_IS_WINDOW(root) || gtk_widget_in_destruction(root)) {
    return nullptr;
  }
  return GTK_WINDOW(g_object_ref(root));
}

// The handle is an address, not a GObject we can inspect or reference yet.
GtkWindow* FindLiveWindow(uint64_t handle) {
  g_autoptr(GList) windows = gtk_window_list_toplevels();
  for (GList* node = windows; node != nullptr; node = node->next) {
    if (node->data != nullptr &&
        reinterpret_cast<uintptr_t>(node->data) == handle &&
        !gtk_widget_in_destruction(GTK_WIDGET(node->data))) {
      return GTK_WINDOW(node->data);
    }
  }
  return nullptr;
}

bool ShowStartupWindow(GtkWindow* window, bool activate) {
  if (window == nullptr) {
    return false;
  }
  const auto handle = reinterpret_cast<uintptr_t>(window);
  gtk_widget_show(GTK_WIDGET(window));
  // GTK signals can destroy the window synchronously, even with a strong ref.
  if (activate && FindLiveWindow(handle) == window) {
    gtk_window_present(window);
  }
  return FindLiveWindow(handle) == window &&
         gtk_widget_get_visible(GTK_WIDGET(window));
}

bool FocusBorrowedWindow(GtkWindow* main_window, uint64_t handle) {
  if (main_window == nullptr) {
    return false;
  }
  GtkWindow* target = FindLiveWindow(handle);
  // desktop_webview_window creates an independent GtkWindow, not the
  // Flutter application window, a dialog or a popup.
  if (target == nullptr || target == main_window ||
      G_OBJECT_TYPE(target) != GTK_TYPE_WINDOW ||
      gtk_window_get_window_type(target) != GTK_WINDOW_TOPLEVEL ||
      gtk_window_get_transient_for(target) != nullptr) {
    return false;
  }
  g_autoptr(GtkWindow) window = GTK_WINDOW(g_object_ref(target));
  gtk_window_deiconify(window);
  if (FindLiveWindow(handle) != window) {
    return false;
  }
  gtk_window_present(window);
  return FindLiveWindow(handle) == window &&
         gtk_widget_get_visible(GTK_WIDGET(window));
}

void HandleMethodCall(FlMethodChannel*, FlMethodCall* call, gpointer data) {
  const gchar* method = fl_method_call_get_name(call);
  const bool show = g_str_equal(method, "showStartupWindow");
  if (!show && !g_str_equal(method, "focusBorrowedWindow")) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  FlValue* args = fl_method_call_get_args(call);
  const auto expected = show ? FL_VALUE_TYPE_BOOL : FL_VALUE_TYPE_INT;
  if (args == nullptr || fl_value_get_type(args) != expected ||
      (!show && fl_value_get_int(args) <= 0)) {
    fl_method_call_respond_error(call, "invalid_arguments",
                                 show ? "Expected a boolean activate flag"
                                      : "Expected a positive window handle",
                                 nullptr, nullptr);
    return;
  }
  // Flutter dispatches platform messages on GTK's main loop.
  if (!g_main_context_is_owner(g_main_context_default())) {
    fl_method_call_respond_error(call, "wrong_thread",
                                 "Window operations require the GTK main loop",
                                 nullptr, nullptr);
    return;
  }

  auto* self = static_cast<XboardDesktopPlugin*>(data);
  g_autoptr(GtkWindow) main_window = RefMainWindow(self);
  bool result;
  if (show) {
    result = ShowStartupWindow(main_window, fl_value_get_bool(args));
  } else {
    result = FocusBorrowedWindow(main_window, fl_value_get_int(args));
    if (!result) {
      fl_method_call_respond_error(call, "window_unavailable",
                                   "Borrowed window is not available", nullptr,
                                   nullptr);
      return;
    }
  }
  g_autoptr(FlValue) value = fl_value_new_bool(result);
  fl_method_call_respond_success(call, value, nullptr);
}

}  // namespace

static void xboard_desktop_plugin_finalize(GObject* object) {
  auto* self = reinterpret_cast<XboardDesktopPlugin*>(object);
  g_weak_ref_clear(&self->view);
  G_OBJECT_CLASS(xboard_desktop_plugin_parent_class)->finalize(object);
}

static void xboard_desktop_plugin_class_init(XboardDesktopPluginClass* klass) {
  G_OBJECT_CLASS(klass)->finalize = xboard_desktop_plugin_finalize;
}

static void xboard_desktop_plugin_init(XboardDesktopPlugin* self) {
  g_weak_ref_init(&self->view, nullptr);
}

void xboard_desktop_plugin_register_with_registrar(FlPluginRegistrar* registrar) {
  auto* self = static_cast<XboardDesktopPlugin*>(
      g_object_new(xboard_desktop_plugin_get_type(), nullptr));
  g_weak_ref_set(&self->view, fl_plugin_registrar_get_view(registrar));
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_autoptr(FlMethodChannel) channel = fl_method_channel_new(
      fl_plugin_registrar_get_messenger(registrar), "xboard/desktop",
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, HandleMethodCall, self,
                                            g_object_unref);
}
