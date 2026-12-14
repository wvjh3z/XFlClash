// Include the production translation unit to exercise its private GTK helper.
#include "xboard_desktop_plugin.cc"

#include <cstdio>

int main(int argc, char** argv) {
  gtk_init(&argc, &argv);
  // Both are plain toplevels, so only identity can exclude the main window.
  auto* main_window = GTK_WINDOW(gtk_window_new(GTK_WINDOW_TOPLEVEL));
  GtkWidget* chat = gtk_window_new(GTK_WINDOW_TOPLEVEL);
  const auto handle = reinterpret_cast<uintptr_t>(chat);

  g_assert_false(FocusBorrowedWindow(main_window, 0));
  g_assert_false(FocusBorrowedWindow(main_window, 1));
  g_assert_false(FocusBorrowedWindow(main_window, reinterpret_cast<uintptr_t>(main_window)));
  g_assert_false(gtk_widget_get_visible(GTK_WIDGET(main_window)));
  g_assert_false(FocusBorrowedWindow(nullptr, handle));
  g_assert_false(gtk_widget_get_visible(chat));
  g_assert_true(FocusBorrowedWindow(main_window, handle));
  g_assert_true(gtk_widget_get_visible(chat));
  gtk_widget_destroy(chat);
  g_assert_false(FocusBorrowedWindow(main_window, handle));
  gtk_widget_destroy(GTK_WIDGET(main_window));
  std::puts("crisp focus controls passed");
}
