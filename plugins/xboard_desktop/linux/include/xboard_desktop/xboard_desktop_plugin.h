#ifndef FLUTTER_PLUGIN_XBOARD_DESKTOP_PLUGIN_H_
#define FLUTTER_PLUGIN_XBOARD_DESKTOP_PLUGIN_H_

#include <flutter_linux/flutter_linux.h>

G_BEGIN_DECLS

#ifdef FLUTTER_PLUGIN_IMPL
#define XBOARD_DESKTOP_EXPORT __attribute__((visibility("default")))
#else
#define XBOARD_DESKTOP_EXPORT
#endif

typedef struct _XboardDesktopPlugin XboardDesktopPlugin;
typedef struct {
  GObjectClass parent_class;
} XboardDesktopPluginClass;

XBOARD_DESKTOP_EXPORT GType xboard_desktop_plugin_get_type(void);
XBOARD_DESKTOP_EXPORT void xboard_desktop_plugin_register_with_registrar(
    FlPluginRegistrar* registrar);

G_END_DECLS

#endif  // FLUTTER_PLUGIN_XBOARD_DESKTOP_PLUGIN_H_
