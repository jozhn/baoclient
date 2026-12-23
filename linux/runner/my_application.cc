#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#include <fontconfig/fontconfig.h>
#include <cstdio>
#include <initializer_list>
#include <sys/stat.h>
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

constexpr size_t kMaxImageBytes = 8 * 1024 * 1024;

static const char* image_type(const guint8* data, size_t size) {
  if (size < 12) return nullptr;
  if (!memcmp(data, "\x89PNG\r\n\x1a\n", 8)) return "image/png";
  if (!memcmp(data, "\xff\xd8\xff", 3)) return "image/jpeg";
  if (!memcmp(data, "GIF87a", 6) || !memcmp(data, "GIF89a", 6)) return "image/gif";
  if (!memcmp(data, "RIFF", 4) && !memcmp(data + 8, "WEBP", 4)) return "image/webp";
  return nullptr;
}

static void append_image(FlValue* images, const guint8* bytes, size_t size,
                         const char* type, const char* name = nullptr) {
  FlValue* image = fl_value_new_map();
  fl_value_set_string_take(image, "bytes", fl_value_new_uint8_list(bytes, size));
  fl_value_set_string_take(image, "type", fl_value_new_string(type));
  if (name) fl_value_set_string_take(image, "name", fl_value_new_string(name));
  fl_value_append_take(images, image);
}

// Never treat text, network URLs or file://other-host/... as local files.
static gchar* local_path(const gchar* uri) {
  g_autofree gchar* host = nullptr;
  gchar* path = g_filename_from_uri(uri, &host, nullptr);
  if (path && ((host && *host && g_ascii_strcasecmp(host, "localhost")) ||
               !g_utf8_validate(path, -1, nullptr))) {
    g_free(path);
    return nullptr;
  }
  return path;
}

static FlValue* file_list(gchar** uris) {
  FlValue* files = fl_value_new_list();
  for (; uris && *uris; ++uris) {
    g_autofree gchar* path = local_path(*uris);
    struct stat info;
    if (!path || stat(path, &info) ||
        !(S_ISREG(info.st_mode) || S_ISDIR(info.st_mode))) continue;
    FlValue* file = fl_value_new_map();
    fl_value_set_string_take(file, "path", fl_value_new_string(path));
    fl_value_set_string_take(file, "directory", fl_value_new_bool(S_ISDIR(info.st_mode)));
    fl_value_append_take(files, file);
  }
  return files;
}

// Only file-manager targets may identify files. Check the header before
// allocating the payload, even for files whose names look like images.
static bool read_image_files(gchar** uris, FlValue* images) {
  size_t remaining = 32 * 1024 * 1024;
  for (; uris && *uris; ++uris) {
    g_autofree gchar* path = local_path(*uris);
    if (!path) continue;
    struct stat info;
    if (stat(path, &info) || !S_ISREG(info.st_mode) || info.st_size < 12) continue;
    FILE* file = fopen(path, "rb");
    if (!file) continue;
    guint8 header[12];
    const char* type = image_type(header, fread(header, 1, sizeof(header), file));
    if (!type) {
      fclose(file);
      continue;
    }
    if (info.st_size > static_cast<off_t>(MIN(remaining, kMaxImageBytes))) {
      fclose(file);
      return false;
    }
    const size_t size = info.st_size;
    g_autofree guint8* bytes = g_new(guint8, size);
    memcpy(bytes, header, sizeof(header));
    const size_t rest = size - sizeof(header);
    const bool complete = fread(bytes + sizeof(header), 1, rest, file) == rest &&
                          fgetc(file) == EOF && !ferror(file);
    fclose(file);
    if (!complete) continue;
    g_autofree gchar* name = g_filename_display_basename(path);
    append_image(images, bytes, size, type, name);
    remaining -= size;
  }
  return true;
}

// GNOME adds a leading copy/cut line. It is not a URI, so local_path
// skips it; pasting a reference never consumes a cut operation.
static gchar** selection_uris(GtkSelectionData* selection) {
  if (!selection) return nullptr;
  gint length = 0;
  const auto* data = gtk_selection_data_get_data_with_length(selection, &length);
  if (!data || length <= 0 || length > 1024 * 1024) return nullptr;
  g_autofree gchar* list = g_strndup(reinterpret_cast<const char*>(data), length);
  return g_uri_list_extract_uris(list);
}

static gchar** clipboard_uris(GtkClipboard* clipboard, GdkAtom target) {
  GtkSelectionData* selection = gtk_clipboard_wait_for_contents(clipboard, target);
  gchar** uris = selection_uris(selection);
  if (selection) gtk_selection_data_free(selection);
  return uris;
}

static void pasteboard_call(FlMethodCall* call) {
  const char* method = fl_method_call_get_name(call);
  GtkClipboard* clipboard = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
  g_autofree GdkAtom* targets = nullptr;
  gint count = 0;
  gtk_clipboard_wait_for_targets(clipboard, &targets, &count);
  const auto has = [&](GdkAtom target) {
    for (int i = 0; i < count; ++i) {
      if (targets[i] == target) return true;
    }
    return false;
  };
  GdkAtom gnome = gdk_atom_intern_static_string("x-special/gnome-copied-files");
  GdkAtom uri_list = gdk_atom_intern_static_string("text/uri-list");
  const bool files = has(uri_list) || has(gnome);
  const bool text = count && gtk_targets_include_text(targets, count);
  GdkAtom image = GDK_NONE;
  for (const char* mime : {"image/gif", "image/webp", "image/png", "image/jpeg"}) {
    GdkAtom target = gdk_atom_intern_static_string(mime);
    if (has(target)) {
      image = target;
      break;
    }
  }
  if (!strcmp(method, "canPaste")) {
    g_autoptr(FlValue) answer = fl_value_new_bool(text || files || image != GDK_NONE);
    fl_method_call_respond_success(call, answer, nullptr);
    return;
  }
  g_auto(GStrv) uris = has(uri_list) ? gtk_clipboard_wait_for_uris(clipboard) : nullptr;
  if ((!uris || !*uris) && has(gnome)) {
    g_strfreev(uris);
    uris = clipboard_uris(clipboard, gnome);
  }
  if (!strcmp(method, "readPasteboardFiles")) {
    g_autoptr(FlValue) result = file_list(uris);
    fl_method_call_respond_success(call, result, nullptr);
    return;
  }
  g_autoptr(FlValue) images = fl_value_new_list();
  bool ok = true;
  if (files) {
    ok = read_image_files(uris, images);
  } else if (!text && image != GDK_NONE) {
    // A spreadsheet selection can also advertise a rendered image.
    GtkSelectionData* selection = gtk_clipboard_wait_for_contents(clipboard, image);
    if (selection) {
      gint size = 0;
      const auto* data = gtk_selection_data_get_data_with_length(selection, &size);
      if (data && size > 0) {
        ok = static_cast<size_t>(size) <= kMaxImageBytes;
        const char* type = image_type(data, size);
        if (ok && type) append_image(images, data, size, type);
      }
      gtk_selection_data_free(selection);
    }
  }
  if (ok) {
    fl_method_call_respond_success(call, images, nullptr);
  } else {
    fl_method_call_respond_error(call, "image_too_large", "Clipboard image limit exceeded", nullptr, nullptr);
  }
}

static const char* menu_string(FlValue* item, const char* key) {
  FlValue* value = fl_value_lookup_string(item, key);
  return value && fl_value_get_type(value) == FL_VALUE_TYPE_STRING
             ? fl_value_get_string(value) : nullptr;
}

static bool menu_coordinate(FlValue* args, const char* key, int* out) {
  FlValue* value = fl_value_lookup_string(args, key);
  if (!value) return false;
  double n;
  if (fl_value_get_type(value) == FL_VALUE_TYPE_FLOAT) {
    n = fl_value_get_float(value);
  } else if (fl_value_get_type(value) == FL_VALUE_TYPE_INT) {
    n = fl_value_get_int(value);
  } else {
    return false;
  }
  if (!(n >= G_MININT && n <= G_MAXINT)) return false;
  *out = static_cast<int>(n + (n < 0 ? -0.5 : 0.5));
  return true;
}

struct MenuPick {
  GtkWidget* menu;
  FlMethodCall* call;
  const char* id;
  bool closing;
};

static void menu_activated(GtkMenuItem* item, MenuPick* pick) {
  // The retained method call owns the item's id until we answer.
  pick->id = menu_string(static_cast<FlValue*>(g_object_get_data(G_OBJECT(item), "item")), "id");
}

static void menu_closed(GtkWidget*, MenuPick* pick) {
  // GTK hides the menu before activating the chosen item. Finish after both
  // signals, also covering cancellation, a failed grab or a hidden window.
  if (pick->closing) return;
  pick->closing = true;
  g_idle_add([](gpointer data) -> gboolean {
    auto* pick = static_cast<MenuPick*>(data);
    g_autoptr(FlValue) result = pick->id ? fl_value_new_string(pick->id) : nullptr;
    gtk_widget_destroy(pick->menu);
    g_object_unref(pick->menu);
    fl_method_call_respond_success(pick->call, result, nullptr);
    g_object_unref(pick->call);
    delete pick;
    return G_SOURCE_REMOVE;
  }, pick);
}

static gboolean menu_key_press(GtkWidget* menu, GdkEventKey* event, gpointer) {
  if ((event->state & gtk_accelerator_get_default_mod_mask()) != GDK_CONTROL_MASK) return FALSE;
  const guint key = gdk_keyval_to_lower(event->keyval);
  g_autoptr(GList) rows = gtk_container_get_children(GTK_CONTAINER(menu));
  for (GList* link = rows; link; link = link->next) {
    GtkWidget* row = GTK_WIDGET(link->data);
    if (key && gtk_widget_is_sensitive(row) &&
        GPOINTER_TO_UINT(g_object_get_data(G_OBJECT(row), "key")) == key) {
      gtk_menu_shell_activate_item(GTK_MENU_SHELL(menu), row, TRUE);
      return TRUE;
    }
  }
  return FALSE;
}

static void show_context_menu(GtkApplication* app, FlMethodCall* call) {
  GtkWindow* window = gtk_application_get_active_window(app);
  GtkWidget* view = window ? gtk_bin_get_child(GTK_BIN(window)) : nullptr;
  FlValue* args = fl_method_call_get_args(call);
  FlValue* items = args && fl_value_get_type(args) == FL_VALUE_TYPE_MAP
                       ? fl_value_lookup_string(args, "items") : nullptr;
  // Flutter and GTK both use logical units. Include any client-side header
  // bar by translating from the Flutter view to the native window.
  GdkRectangle rect = {0, 0, 1, 1};
  int x, y;
  if (!view || !gtk_widget_get_mapped(view) || !items ||
      fl_value_get_type(items) != FL_VALUE_TYPE_LIST ||
      !menu_coordinate(args, "x", &x) || !menu_coordinate(args, "y", &y) ||
      !gtk_widget_translate_coordinates(view, GTK_WIDGET(window), x, y, &rect.x, &rect.y)) {
    fl_method_call_respond_success(call, nullptr, nullptr);
    return;
  }

  GtkWidget* menu = gtk_menu_new();
  g_object_ref_sink(menu);
  gtk_menu_attach_to_widget(GTK_MENU(menu), view, nullptr);
  auto* pick = new MenuPick{menu, FL_METHOD_CALL(g_object_ref(call)), nullptr, false};
  bool has_items = false;
  for (size_t i = 0; i < fl_value_get_length(items); ++i) {
    FlValue* item = fl_value_get_list_value(items, i);
    if (fl_value_get_type(item) != FL_VALUE_TYPE_MAP) continue;
    FlValue* separator = fl_value_lookup_string(item, "separator");
    if (separator && fl_value_get_type(separator) == FL_VALUE_TYPE_BOOL &&
        fl_value_get_bool(separator)) {
      gtk_menu_shell_append(GTK_MENU_SHELL(menu), gtk_separator_menu_item_new());
      continue;
    }
    const char* label = menu_string(item, "label");
    if (!label || !menu_string(item, "id")) continue;
    GtkWidget* row = gtk_menu_item_new_with_label(label);
    FlValue* enabled = fl_value_lookup_string(item, "enabled");
    if (enabled && fl_value_get_type(enabled) == FL_VALUE_TYPE_BOOL) {
      gtk_widget_set_sensitive(row, fl_value_get_bool(enabled));
    }
    const char* key = menu_string(item, "key");
    if (key && g_utf8_strlen(key, -1) == 1) {
      guint symbol = gdk_keyval_to_lower(gdk_unicode_to_keyval(g_utf8_get_char(key)));
      gtk_accel_label_set_accel(GTK_ACCEL_LABEL(gtk_bin_get_child(GTK_BIN(row))),
                                symbol, GDK_CONTROL_MASK);
      g_object_set_data(G_OBJECT(row), "key", GUINT_TO_POINTER(symbol));
    }
    g_object_set_data(G_OBJECT(row), "item", item);
    g_signal_connect(row, "activate", G_CALLBACK(menu_activated), pick);
    gtk_menu_shell_append(GTK_MENU_SHELL(menu), row);
    has_items = true;
  }
  g_signal_connect(menu, "key-press-event", G_CALLBACK(menu_key_press), nullptr);
  g_signal_connect(menu, "hide", G_CALLBACK(menu_closed), pick);
  g_signal_connect(menu, "destroy", G_CALLBACK(menu_closed), pick);
  g_signal_connect_object(view, "unmap", G_CALLBACK(gtk_menu_popdown), menu, G_CONNECT_SWAPPED);
  if (has_items) {
    gtk_widget_show_all(menu);
    gtk_menu_popup_at_rect(GTK_MENU(menu), gtk_widget_get_window(GTK_WIDGET(window)),
                           &rect, GDK_GRAVITY_NORTH_WEST, GDK_GRAVITY_NORTH_WEST, nullptr);
  }
  if (!gtk_widget_get_mapped(menu)) menu_closed(menu, pick);
}

static void window_call(FlMethodChannel*, FlMethodCall* call, gpointer data) {
  const char* method = fl_method_call_get_name(call);
  if (!strcmp(method, "showContextMenu")) {
    show_context_menu(GTK_APPLICATION(data), call);
    return;
  }
  if (!strcmp(method, "canPaste") || !strcmp(method, "readPasteboardFiles") ||
      !strcmp(method, "readPasteboardImages")) {
    pasteboard_call(call);
    return;
  }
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

// GTK reports positions in the view's logical pixels. Ask Dart which region
// is under the pointer; fetch the selection only once the user lets go.
struct DragReply {
  GdkDragContext* context;
  guint time;
  bool drop;
};

static void drag_reply(GObject* source, GAsyncResult* result, gpointer data) {
  auto* reply = static_cast<DragReply*>(data);
  g_autoptr(FlMethodResponse) response = fl_method_channel_invoke_method_finish(
      FL_METHOD_CHANNEL(source), result, nullptr);
  FlValue* value = FL_IS_METHOD_SUCCESS_RESPONSE(response)
      ? fl_method_success_response_get_result(FL_METHOD_SUCCESS_RESPONSE(response))
      : nullptr;
  const bool accepted = value && fl_value_get_type(value) == FL_VALUE_TYPE_BOOL &&
                        fl_value_get_bool(value);
  auto* context = reply->context;
  if (reply->drop) {
    gtk_drag_finish(context, accepted, FALSE, reply->time);
  } else if (g_object_get_data(G_OBJECT(context), "bao-motion") == reply) {
    // Ignore answers overtaken by another motion, a leave or a drop.
    g_object_set_data(G_OBJECT(context), "bao-motion", nullptr);
    gdk_drag_status(context, accepted ? GDK_ACTION_COPY : GdkDragAction(0), reply->time);
  }
  g_object_unref(context);
  delete reply;
}

static void send_drag(FlMethodChannel* channel, GdkDragContext* context,
                      gint x, gint y, guint time, FlValue* files) {
  const bool drop = files != nullptr;
  auto* reply = new DragReply{GDK_DRAG_CONTEXT(g_object_ref(context)), time, drop};
  g_object_set_data(G_OBJECT(context), "bao-motion", drop ? nullptr : reply);
  g_autoptr(FlValue) args = fl_value_new_map();
  fl_value_set_string_take(args, "x", fl_value_new_int(x));
  fl_value_set_string_take(args, "y", fl_value_new_int(y));
  fl_value_set_string_take(args, "files", drop ? files : fl_value_new_list());
  fl_method_channel_invoke_method(channel, drop ? "drop" : "dragUpdate", args,
                                  nullptr, drag_reply, reply);
}

static gboolean drag_motion(GtkWidget* view, GdkDragContext* context, gint x,
                            gint y, guint time, FlMethodChannel* channel) {
  if (!(gdk_drag_context_get_actions(context) & GDK_ACTION_COPY) ||
      gtk_drag_dest_find_target(view, context, nullptr) == GDK_NONE) return FALSE;
  send_drag(channel, context, x, y, time, nullptr);
  return TRUE;
}

static void drag_leave(GtkWidget*, GdkDragContext* context, guint, FlMethodChannel* channel) {
  g_object_set_data(G_OBJECT(context), "bao-motion", nullptr);
  fl_method_channel_invoke_method(channel, "dragExit", nullptr, nullptr, nullptr, nullptr);
}

static gboolean drag_drop(GtkWidget* view, GdkDragContext* context, gint, gint,
                          guint time, gpointer) {
  GdkAtom target = gtk_drag_dest_find_target(view, context, nullptr);
  if (target == GDK_NONE || !(gdk_drag_context_get_actions(context) & GDK_ACTION_COPY)) {
    return FALSE;
  }
  gtk_drag_get_data(view, context, target, time);
  return TRUE;
}

static void drag_received(GtkWidget*, GdkDragContext* context, gint x, gint y,
                          GtkSelectionData* selection, guint, guint time,
                          FlMethodChannel* channel) {
  g_auto(GStrv) uris = selection_uris(selection);
  send_drag(channel, context, x, y, time, file_list(uris));
}

static void setup_file_drop(FlView* view, FlMethodCodec* codec) {
  auto* channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)), "baocode/drop", codec);
  g_object_set_data_full(G_OBJECT(view), "bao-drop", channel, g_object_unref);
  // No GTK_DEST_DEFAULT_DROP: only Dart's answer can finish the drop.
  gtk_drag_dest_set(GTK_WIDGET(view), GtkDestDefaults(0), nullptr, 0, GDK_ACTION_COPY);
  gtk_drag_dest_add_uri_targets(GTK_WIDGET(view));
  g_signal_connect(view, "drag-motion", G_CALLBACK(drag_motion), channel);
  g_signal_connect(view, "drag-leave", G_CALLBACK(drag_leave), channel);
  g_signal_connect(view, "drag-drop", G_CALLBACK(drag_drop), channel);
  g_signal_connect(view, "drag-data-received", G_CALLBACK(drag_received), channel);
}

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
                                            self, nullptr);
  setup_file_drop(view, FL_METHOD_CODEC(codec));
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
