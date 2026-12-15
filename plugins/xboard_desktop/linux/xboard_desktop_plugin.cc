#include "include/xboard_desktop/xboard_desktop_plugin.h"

#include <gtk/gtk.h>

#include <cstdint>

struct _XboardDesktopPlugin {
  GObject parent_instance;
  GWeakRef view;
  GWeakRef startup_channel;
  GSimpleAction* startup_action;
  gulong removed_handler;
  bool listening;
  bool pending;
};

G_DEFINE_TYPE(XboardDesktopPlugin, xboard_desktop_plugin, G_TYPE_OBJECT)

namespace {

constexpr char kActivate[] = "activate-window";

void SendStartup(XboardDesktopPlugin* self, const char* event) {
  g_autoptr(FlMethodChannel) channel =
      FL_METHOD_CHANNEL(g_weak_ref_get(&self->startup_channel));
  if (channel != nullptr) {
    fl_method_channel_invoke_method(channel, event, nullptr, nullptr,
                                    nullptr, nullptr);
  }
}

void ActivateStartup(GSimpleAction* action, GVariant*, XboardDesktopPlugin* self) {
  if (action != self->startup_action) return;
  if (self->listening) {
    SendStartup(self, "activate");
  } else {
    self->pending = true;
  }
}

void ActionRemoved(GActionGroup* group, const gchar* name,
                   XboardDesktopPlugin* self) {
  if (!g_str_equal(name, kActivate)) return;
  // GActionMap emits removal while replacing the temporary action. Do not
  // mutate the map from this callback or assume binding and observe are FIFO.
  g_signal_handler_disconnect(group, self->removed_handler);
  self->removed_handler = 0;
  g_clear_object(&self->startup_action);
  if (self->listening) SendStartup(self, "handoff");
}

void StopStartup(XboardDesktopPlugin* self) {
  self->listening = false;
  self->pending = false;
  if (self->startup_action == nullptr) return;
  GApplication* app = g_application_get_default();
  if (app != nullptr && self->removed_handler != 0 &&
      g_signal_handler_is_connected(app, self->removed_handler)) {
    g_signal_handler_disconnect(app, self->removed_handler);
    self->removed_handler = 0;
  }
  // Rust replaces our action by name. Never remove its replacement.
  if (app != nullptr &&
      g_action_map_lookup_action(G_ACTION_MAP(app), kActivate) ==
          G_ACTION(self->startup_action)) {
    g_action_map_remove_action(G_ACTION_MAP(app), kActivate);
  }
  g_clear_object(&self->startup_action);
}

void HandleStartup(FlMethodChannel*, FlMethodCall* call, gpointer data) {
  if (!g_main_context_is_owner(g_main_context_default())) {
    fl_method_call_respond_error(call, "wrong_thread",
                                 "Startup signals require the GTK main loop",
                                 nullptr, nullptr);
    return;
  }
  auto* self = static_cast<XboardDesktopPlugin*>(data);
  const gchar* method = fl_method_call_get_name(call);
  if (g_str_equal(method, "listen")) {
    self->listening = true;
    if (self->pending) {
      self->pending = false;
      SendStartup(self, "activate");
    }
    g_autoptr(FlValue) wait = fl_value_new_bool(self->startup_action != nullptr);
    fl_method_call_respond_success(call, wait, nullptr);
    return;
  } else if (g_str_equal(method, "cancel")) {
    StopStartup(self);
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  fl_method_call_respond_success(call, nullptr, nullptr);
}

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
  const bool suppress_focus = !activate && gtk_window_get_focus_on_map(window);
  if (suppress_focus) gtk_window_set_focus_on_map(window, FALSE);
  gtk_widget_show(GTK_WIDGET(window));
  // GTK signals can destroy the window synchronously, even with a strong ref.
  if (suppress_focus && FindLiveWindow(handle) == window) {
    gtk_window_set_focus_on_map(window, TRUE);
  }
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
  StopStartup(self);
  g_weak_ref_clear(&self->startup_channel);
  g_weak_ref_clear(&self->view);
  G_OBJECT_CLASS(xboard_desktop_plugin_parent_class)->finalize(object);
}

static void xboard_desktop_plugin_class_init(XboardDesktopPluginClass* klass) {
  G_OBJECT_CLASS(klass)->finalize = xboard_desktop_plugin_finalize;
}

static void xboard_desktop_plugin_init(XboardDesktopPlugin* self) {
  g_weak_ref_init(&self->view, nullptr);
  g_weak_ref_init(&self->startup_channel, nullptr);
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
  g_autoptr(FlMethodChannel) startup = fl_method_channel_new(
      fl_plugin_registrar_get_messenger(registrar), "xboard/desktop/startup",
      FL_METHOD_CODEC(codec));
  g_weak_ref_set(&self->startup_channel, startup);
  fl_method_channel_set_method_call_handler(startup, HandleStartup,
                                            g_object_ref(self), g_object_unref);
  GApplication* app = g_application_get_default();
  if (app != nullptr &&
      !g_action_map_lookup_action(G_ACTION_MAP(app), kActivate)) {
    self->startup_action = g_simple_action_new(kActivate, nullptr);
    g_signal_connect_object(self->startup_action, "activate",
                            G_CALLBACK(ActivateStartup), self, GConnectFlags(0));
    self->removed_handler = g_signal_connect_object(
        app, "action-removed", G_CALLBACK(ActionRemoved), self,
        GConnectFlags(0));
    g_action_map_add_action(G_ACTION_MAP(app), G_ACTION(self->startup_action));
  }
}
