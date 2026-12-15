#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#include <fontconfig/fontconfig.h>
#include <initializer_list>
#include <cstring>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"

// codeFontFiles: for each family named, the files of its regular, bold,
// italic and bold italic faces as Fontconfig matches them, for the app to
// load itself (see linux_code_fonts.dart), and whether it is installed at
// all. FcFontMatch answers with a substitute too, so only a face of the
// family itself counts (for `monospace`, any monospaced one). A face in a
// collection but its first is installed without a file: Flutter's loader
// reads only the first.
static FlValue* code_font_files(FlValue* args) {
  FlValue* result = fl_value_new_map();
  if (fl_value_get_type(args) != FL_VALUE_TYPE_LIST) return result;
  for (size_t i = 0; i < fl_value_get_length(args); ++i) {
    FlValue* value = fl_value_get_list_value(args, i);
    if (fl_value_get_type(value) != FL_VALUE_TYPE_STRING) continue;
    const auto* family = reinterpret_cast<const FcChar8*>(fl_value_get_string(value));
    // Taken by the entry below: g_steal_pointer gives a gpointer in C++
    // with the GLib the release builds use.
    FlValue* files = fl_value_new_list();
    bool installed = false;
    for (int weight : {FC_WEIGHT_REGULAR, FC_WEIGHT_BOLD}) {
      for (int slant : {FC_SLANT_ROMAN, FC_SLANT_ITALIC}) {
        FcPattern* query = FcPatternCreate();
        FcPatternAddString(query, FC_FAMILY, family);
        FcPatternAddInteger(query, FC_WEIGHT, weight);
        FcPatternAddInteger(query, FC_SLANT, slant);
        FcConfigSubstitute(nullptr, query, FcMatchPattern);
        FcDefaultSubstitute(query);
        FcResult status;
        FcPattern* match = FcFontMatch(nullptr, query, &status);
        FcPatternDestroy(query);
        if (match == nullptr) continue;
        FcChar8* name;
        bool exact = false;
        for (int j = 0; FcPatternGetString(match, FC_FAMILY, j, &name) == FcResultMatch; ++j) {
          if (FcStrCmpIgnoreCase(family, name) == 0) exact = true;
        }
        int spacing = 0;
        if (FcStrCmpIgnoreCase(family, reinterpret_cast<const FcChar8*>("monospace")) == 0) {
          exact = FcPatternGetInteger(match, FC_SPACING, 0, &spacing) == FcResultMatch &&
                  spacing == FC_MONO;
        }
        installed = installed || exact;
        FcChar8* path;
        int index;
        if (exact && FcPatternGetInteger(match, FC_INDEX, 0, &index) == FcResultMatch &&
            index == 0 && FcPatternGetString(match, FC_FILE, 0, &path) == FcResultMatch) {
          fl_value_append_take(files, fl_value_new_string(reinterpret_cast<const char*>(path)));
        }
        FcPatternDestroy(match);
      }
    }
    FlValue* entry = fl_value_new_map();
    fl_value_set_string_take(entry, "files", files);
    fl_value_set_string_take(entry, "installed", fl_value_new_bool(installed));
    fl_value_set_string_take(result, fl_value_get_string(value), entry);
  }
  return result;
}

static void window_call(FlMethodChannel*, FlMethodCall* call, gpointer) {
  if (strcmp(fl_method_call_get_name(call), "writePasteboardImage") == 0) {
    FlValue* args = fl_method_call_get_args(call);
    FlValue* bytes = fl_value_get_type(args) == FL_VALUE_TYPE_MAP
                         ? fl_value_lookup_string(args, "bytes") : nullptr;
    g_autoptr(GdkPixbufLoader) loader = gdk_pixbuf_loader_new();
    const bool loaded = bytes && fl_value_get_type(bytes) == FL_VALUE_TYPE_UINT8_LIST &&
        gdk_pixbuf_loader_write(loader, fl_value_get_uint8_list(bytes),
                                fl_value_get_length(bytes), nullptr);
    const bool done = gdk_pixbuf_loader_close(loader, nullptr);
    GdkPixbuf* image = loaded && done ? gdk_pixbuf_loader_get_pixbuf(loader) : nullptr;
    if (image) gtk_clipboard_set_image(gtk_clipboard_get(GDK_SELECTION_CLIPBOARD), image);
    g_autoptr(FlValue) answer = fl_value_new_bool(image != nullptr);
    fl_method_call_respond_success(call, answer, nullptr);
    return;
  }
  if (strcmp(fl_method_call_get_name(call), "codeFontFiles") != 0) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  g_autoptr(FlValue) result = code_font_files(fl_method_call_get_args(call));
  fl_method_call_respond_success(call, result, nullptr);
}

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  FlMethodChannel* window_channel;
  GtkStatusIcon* tray;
  GtkWidget* menu;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// GTK3's XEmbed tray is optional. Keep the window reachable on desktops
// without a tray host (including many Wayland sessions).
G_GNUC_BEGIN_IGNORE_DEPRECATIONS
static gboolean close_to_tray(GtkWidget* window, GdkEvent*, MyApplication* self) {
  if (self->tray && gtk_status_icon_is_embedded(self->tray)) {
    gtk_widget_hide(window);
    return TRUE;
  }
  return FALSE;
}

static void tray_menu(GtkStatusIcon* icon, guint button, guint time,
                      GtkWidget* menu) {
  gtk_menu_popup(GTK_MENU(menu), nullptr, nullptr, gtk_status_icon_position_menu,
                 icon, button, time);
}

static void setup_tray(MyApplication* self, GtkWindow* window, FlDartProject* project) {
  g_autofree gchar* icon = g_build_filename(
      fl_dart_project_get_assets_path(project), "assets", "app_icon.png", nullptr);
  self->tray = gtk_status_icon_new_from_file(icon);
  gtk_status_icon_set_tooltip_text(self->tray, "BaoClient");
  self->menu = gtk_menu_new();
  auto* show = gtk_menu_item_new_with_label("显示");
  auto* quit = gtk_menu_item_new_with_label("退出");
  gtk_menu_shell_append(GTK_MENU_SHELL(self->menu), show);
  gtk_menu_shell_append(GTK_MENU_SHELL(self->menu), quit);
  gtk_widget_show_all(self->menu);
  g_signal_connect_swapped(show, "activate", G_CALLBACK(gtk_window_present), window);
  g_signal_connect_swapped(quit, "activate", G_CALLBACK(g_application_quit), self);
  g_signal_connect_swapped(self->tray, "activate", G_CALLBACK(gtk_window_present), window);
  g_signal_connect(self->tray, "popup-menu", G_CALLBACK(tray_menu), self->menu);
  g_signal_connect(window, "delete-event", G_CALLBACK(close_to_tray), self);
}
G_GNUC_END_IGNORE_DEPRECATIONS

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  if (auto* existing = gtk_application_get_active_window(GTK_APPLICATION(application))) {
    gtk_window_present(existing);
    return;
  }
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // Use a header bar when running in GNOME as this is the common style used
  // by applications and is the setup most users will be using (e.g. Ubuntu
  // desktop).
  // If running on X and not using GNOME then just use a traditional title bar
  // in case the window manager does more exotic layout, e.g. tiling.
  // If running on Wayland assume the header bar will work (may need changing
  // if future cases occur).
  gboolean use_header_bar = TRUE;
#ifdef GDK_WINDOWING_X11
  GdkScreen* screen = gtk_window_get_screen(window);
  if (GDK_IS_X11_SCREEN(screen)) {
    const gchar* wm_name = gdk_x11_screen_get_window_manager_name(screen);
    if (g_strcmp0(wm_name, "GNOME Shell") != 0) {
      use_header_bar = FALSE;
    }
  }
#endif
  if (use_header_bar) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, "BaoClient");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  } else {
    gtk_window_set_title(window, "BaoClient");
  }

  gtk_window_set_default_size(window, 1280, 720);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_clear_object(&self->window_channel);
  self->window_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)), "baocode/window",
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->window_channel, window_call,
                                            nullptr, nullptr);
  setup_tray(self, window, project);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_object(&self->window_channel);
  g_clear_object(&self->tray);
  g_clear_object(&self->menu);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     0, nullptr));
}
