#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  GtkWindow* window;
  GtkHeaderBar* header_bar;
  GtkCssProvider* chrome_css_provider;
  FlMethodChannel* drop_channel;
  FlMethodChannel* chrome_channel;
  gboolean drag_active;
};

static const gchar* lookup_string_arg(FlValue* args, const gchar* key, const gchar* fallback) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) return fallback;
  FlValue* val = fl_value_lookup_string(args, key);
  if (val != nullptr && fl_value_get_type(val) == FL_VALUE_TYPE_STRING) {
    return fl_value_get_string(val);
  }
  return fallback;
}

static void on_chrome_method_call(FlMethodChannel* channel, FlMethodCall* method_call, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);

  if (g_strcmp0(method, "applyChromeStyle") == 0 && self->window != nullptr) {
    gboolean is_dark = FALSE;
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* dark_val = fl_value_lookup_string(args, "isDark");
      if (dark_val != nullptr && fl_value_get_type(dark_val) == FL_VALUE_TYPE_BOOL) {
        is_dark = fl_value_get_bool(dark_val);
      }
    }
    const gchar* bg = lookup_string_arg(args, "background", is_dark ? "#111113" : "#FFFFFF");
    const gchar* fg = lookup_string_arg(args, "foreground", is_dark ? "#F2F2F4" : "#121214");
    const gchar* border = lookup_string_arg(args, "border", is_dark ? "#2B2B30" : "#E4E4E9");
    const gchar* secondary = lookup_string_arg(args, "secondary", is_dark ? "#28282D" : "#ECECF0");
    const gchar* accent = lookup_string_arg(args, "accent", is_dark ? "#323238" : "#E2E2E8");

    GtkSettings* gtk_settings = gtk_settings_get_default();
    if (gtk_settings != nullptr) {
      g_object_set(gtk_settings, "gtk-application-prefer-dark-theme", is_dark, nullptr);
    }

    if (self->header_bar != nullptr) {
      if (self->chrome_css_provider == nullptr) {
        self->chrome_css_provider = gtk_css_provider_new();
        GdkScreen* screen = gtk_window_get_screen(self->window);
        if (screen != nullptr) {
          gtk_style_context_add_provider_for_screen(
              screen,
              GTK_STYLE_PROVIDER(self->chrome_css_provider),
              GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
        }
      }
      g_autofree gchar* css = g_strdup_printf(
          "headerbar.ink-headerbar { background-image: none; background-color: %s; color: %s; "
          "border-bottom: 1px solid %s; box-shadow: none; }"
          "headerbar.ink-headerbar button.titlebutton { border-radius: 999px; color: %s; background: transparent; box-shadow: none; }"
          "headerbar.ink-headerbar button.titlebutton:hover { background-color: %s; }"
          "headerbar.ink-headerbar button.titlebutton:active { background-color: %s; }",
          bg, fg, border, fg, secondary, accent);
      gtk_css_provider_load_from_data(self->chrome_css_provider, css, -1, nullptr);
    }
    fl_method_call_respond_success(method_call, nullptr, nullptr);
    return;
  }

  if (g_strcmp0(method, "setWindowTitle") == 0 && self->window != nullptr) {
    const gchar* title = lookup_string_arg(args, "title", "FolioAgent");
    if (self->header_bar != nullptr) {
      gtk_header_bar_set_title(self->header_bar, title);
    }
    gtk_window_set_title(self->window, title);
    fl_method_call_respond_success(method_call, nullptr, nullptr);
    return;
  }

  if (g_strcmp0(method, "showWindowMenu") == 0) {
    fl_method_call_respond_success(method_call, nullptr, nullptr);
    return;
  }

  fl_method_call_respond_not_implemented(method_call, nullptr);
}

static gboolean on_drag_motion(GtkWidget* widget, GdkDragContext* context, gint x, gint y, guint time, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (!self->drag_active && self->drop_channel != nullptr) {
    self->drag_active = TRUE;
    fl_method_channel_invoke_method(self->drop_channel, "onDragEntered", nullptr, nullptr, nullptr, nullptr);
  }
  gdk_drag_status(context, GDK_ACTION_COPY, time);
  return TRUE;
}

static void on_drag_leave(GtkWidget* widget, GdkDragContext* context, guint time, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (self->drag_active && self->drop_channel != nullptr) {
    self->drag_active = FALSE;
    fl_method_channel_invoke_method(self->drop_channel, "onDragExited", nullptr, nullptr, nullptr, nullptr);
  }
}

static void on_drag_data_received(
    GtkWidget* widget,
    GdkDragContext* context,
    gint x,
    gint y,
    GtkSelectionData* selection_data,
    guint info,
    guint time,
    gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  self->drag_active = FALSE;

  gboolean success = FALSE;
  if (self->drop_channel != nullptr && selection_data != nullptr && gtk_selection_data_get_length(selection_data) > 0) {
    gchar** uris = gtk_selection_data_get_uris(selection_data);
    if (uris != nullptr) {
      g_autoptr(FlValue) path_list = fl_value_new_list();
      for (gchar** iter = uris; *iter != nullptr; ++iter) {
        g_autofree gchar* filename = g_filename_from_uri(*iter, nullptr, nullptr);
        if (filename != nullptr && filename[0] != '\0') {
          fl_value_append_take(path_list, fl_value_new_string(filename));
        }
      }
      g_strfreev(uris);
      if (fl_value_get_length(path_list) > 0) {
        g_autoptr(FlValue) args = fl_value_new_map();
        fl_value_set_string_take(args, "paths", fl_value_ref(path_list));
        fl_method_channel_invoke_method(self->drop_channel, "onPathsDropped", args, nullptr, nullptr, nullptr);
        success = TRUE;
      }
    }
  }
  gtk_drag_finish(context, success, FALSE, time);
}

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  self->window = window;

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
    self->header_bar = header_bar;
    gtk_style_context_add_class(gtk_widget_get_style_context(GTK_WIDGET(header_bar)), "ink-headerbar");
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, "FolioAgent");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  } else {
    self->header_bar = nullptr;
    gtk_window_set_title(window, "FolioAgent");
  }

  gtk_window_set_default_size(window, 1280, 720);

  g_autofree gchar* exe_path = g_file_read_link("/proc/self/exe", nullptr);
  if (exe_path != nullptr) {
    g_autofree gchar* exe_dir = g_path_get_dirname(exe_path);
    g_autofree gchar* icon_path = g_build_filename(exe_dir, "data", "app_icon.png", nullptr);
    if (g_file_test(icon_path, G_FILE_TEST_EXISTS)) {
      gtk_window_set_icon_from_file(window, icon_path, nullptr);
    }
  }

  gtk_widget_show(GTK_WIDGET(window));

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  g_autoptr(FlStandardMethodCodec) drop_codec = fl_standard_method_codec_new();
  FlEngine* engine = fl_view_get_engine(view);
  self->drop_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(engine),
      "dev.folioagent.app/desktop_drop",
      FL_METHOD_CODEC(drop_codec));

  g_autoptr(FlStandardMethodCodec) chrome_codec = fl_standard_method_codec_new();
  self->chrome_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(engine),
      "dev.folioagent.app/window_chrome",
      FL_METHOD_CODEC(chrome_codec));
  fl_method_channel_set_method_call_handler(self->chrome_channel, on_chrome_method_call, self, nullptr);

  static GtkTargetEntry drop_targets[] = {
      {const_cast<gchar*>("text/uri-list"), 0, 0},
  };
  gtk_drag_dest_set(GTK_WIDGET(view), GTK_DEST_DEFAULT_ALL, drop_targets, G_N_ELEMENTS(drop_targets), GDK_ACTION_COPY);
  g_signal_connect(view, "drag-motion", G_CALLBACK(on_drag_motion), self);
  g_signal_connect(view, "drag-leave", G_CALLBACK(on_drag_leave), self);
  g_signal_connect(view, "drag-data-received", G_CALLBACK(on_drag_data_received), self);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application, gchar*** arguments, int* exit_status) {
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
  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_object(&self->drop_channel);
  g_clear_object(&self->chrome_channel);
  g_clear_object(&self->chrome_css_provider);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line = my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID,
                                     "flags", G_APPLICATION_NON_UNIQUE,
                                     nullptr));
}
