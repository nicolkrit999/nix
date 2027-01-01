/* The shelf's bar icon, a Waybar CFFI module: drop files on it, drag all of them from it, click it for
   the popup. Only reads the list; every change goes through waybar-shelf (shelf.py). */
#include <gtk/gtk.h>
#include <json-glib/json-glib.h>
#include <signal.h>
#include <string.h>

#include "waybar_cffi_module.h"

const size_t wbcffi_version = 2;

#define OWN_TARGET "application/x-waybar-shelf"

typedef struct {
  GtkWidget *area, *label;
  GFileMonitor *monitor;
  char *format, *format_empty, *command, *popup_command;
  char **drag_uris;
  guint flash;
  gboolean dragged, failed;
} Shelf;

static char *state_dir(void) {
  return g_build_filename(g_get_user_state_dir(), "waybar-shelf", NULL);
}

/* The held URIs, newest first. */
static GPtrArray *read_list(void) {
  GPtrArray *uris = g_ptr_array_new_with_free_func(g_free);
  char *dir = state_dir(), *path = g_build_filename(dir, "items.json", NULL);
  JsonParser *parser = json_parser_new();
  if (json_parser_load_from_file(parser, path, NULL)) {
    JsonNode *root = json_parser_get_root(parser);
    if (root && JSON_NODE_HOLDS_OBJECT(root)) {
      JsonNode *items = json_object_get_member(json_node_get_object(root), "items");
      if (items && JSON_NODE_HOLDS_ARRAY(items)) {
        JsonArray *array = json_node_get_array(items);
        for (guint i = 0; i < json_array_get_length(array); i++) {
          JsonNode *node = json_array_get_element(array, i);
          if (!JSON_NODE_HOLDS_OBJECT(node))
            continue;
          const char *uri = json_object_get_string_member_with_default(json_node_get_object(node), "uri", NULL);
          if (uri)
            g_ptr_array_add(uris, g_strdup(uri));
        }
      }
    }
  }
  g_object_unref(parser);
  g_free(path);
  g_free(dir);
  return uris;
}

static void refresh(Shelf *s) {
  GPtrArray *uris = read_list();
  char *count = g_strdup_printf("%u", uris->len);
  char **parts = g_strsplit(uris->len ? s->format : s->format_empty, "{}", -1);
  char *markup = g_strjoinv(count, parts);
  char *tip = uris->len == 0 ? g_strdup("Drop files here to hold them")
              : g_strdup_printf("%u on the shelf\nDrag to take them all, click to open", uris->len);
  gtk_label_set_markup(GTK_LABEL(s->label), markup);
  gtk_widget_set_tooltip_text(s->area, tip);
  /* Nothing to drag from an empty shelf. */
  if (uris->len) {
    static const GtkTargetEntry targets[] = {{"text/uri-list", 0, 0}, {OWN_TARGET, 0, 1}};
    gtk_drag_source_set(s->area, GDK_BUTTON1_MASK, targets, G_N_ELEMENTS(targets), GDK_ACTION_COPY);
  } else {
    gtk_drag_source_unset(s->area);
  }
  g_free(tip);
  g_free(markup);
  g_strfreev(parts);
  g_free(count);
  g_ptr_array_unref(uris);
}

static void changed(GFileMonitor *m, GFile *file, GFile *other, GFileMonitorEvent event, gpointer data) {
  refresh(data);
}

/* Waybar blocks signals that the processes it starts need. */
static void unblock(gpointer data) {
  sigset_t none;
  sigemptyset(&none);
  sigprocmask(SIG_SETMASK, &none, NULL);
}

static void spawn(char **argv) {
  GError *error = NULL;
  if (!g_spawn_async(NULL, argv, NULL, G_SPAWN_DEFAULT, unblock, NULL, NULL, &error)) {
    g_warning("waybar-shelf: %s", error->message);
    g_error_free(error);
  }
}

static void report(Shelf *s, const char *action, char **uris) {
  GPtrArray *argv = g_ptr_array_new();
  g_ptr_array_add(argv, s->command);
  g_ptr_array_add(argv, (char *)action);
  for (; *uris; uris++)
    g_ptr_array_add(argv, *uris);
  g_ptr_array_add(argv, NULL);
  spawn((char **)argv->pdata);
  g_ptr_array_free(argv, TRUE);
}

static void style(Shelf *s, const char *name, gboolean on) {
  GtkStyleContext *context = gtk_widget_get_style_context(s->label);
  if (on)
    gtk_style_context_add_class(context, name);
  else
    gtk_style_context_remove_class(context, name);
}

static gboolean unflash(gpointer data) {
  Shelf *s = data;
  s->flash = 0;
  style(s, "flash", FALSE);
  return G_SOURCE_REMOVE;
}

/* A drag from the shelf itself is not a new file. */
static gboolean acceptable(GtkWidget *w, GdkDragContext *context) {
  for (GList *l = gdk_drag_context_list_targets(context); l; l = l->next) {
    char *name = gdk_atom_name(l->data);
    gboolean own = strcmp(name, OWN_TARGET) == 0;
    g_free(name);
    if (own)
      return FALSE;
  }
  return gtk_drag_dest_find_target(w, context, NULL) != GDK_NONE;
}

static gboolean motion(GtkWidget *w, GdkDragContext *context, int x, int y, guint time, gpointer data) {
  if (!acceptable(w, context)) {
    gdk_drag_status(context, 0, time);
    return FALSE;
  }
  style(data, "drop", TRUE);
  gdk_drag_status(context, GDK_ACTION_COPY, time);
  return TRUE;
}

static void leave(GtkWidget *w, GdkDragContext *context, guint time, gpointer data) {
  style(data, "drop", FALSE);
}

/* A proper URI list wins; Gecko link drags offer only text/x-moz-url. */
static GdkAtom wanted(GtkWidget *w, GdkDragContext *context) {
  GdkAtom list = gdk_atom_intern_static_string("text/uri-list");
  if (g_list_find(gdk_drag_context_list_targets(context), list))
    return list;
  return gtk_drag_dest_find_target(w, context, NULL);
}

/* UTF-16 lines alternating URL and title. */
static char **moz_uris(GtkSelectionData *selection) {
  int length = gtk_selection_data_get_length(selection);
  if (length < 2)
    return NULL;
  char *text = g_utf16_to_utf8((const gunichar2 *)gtk_selection_data_get_data(selection), length / 2, NULL, NULL, NULL);
  if (!text)
    return NULL;
  char **lines = g_strsplit(text, "\n", -1);
  GPtrArray *uris = g_ptr_array_new();
  for (guint i = 0, n = g_strv_length(lines); i < n; i += 2)
    g_ptr_array_add(uris, g_strdup(lines[i]));
  g_ptr_array_add(uris, NULL);
  g_strfreev(lines);
  g_free(text);
  return (char **)g_ptr_array_free(uris, FALSE);
}

static gboolean drop(GtkWidget *w, GdkDragContext *context, int x, int y, guint time, gpointer data) {
  if (!acceptable(w, context))
    return FALSE;
  gtk_drag_get_data(w, context, wanted(w, context), time);
  return TRUE;
}

static void received(GtkWidget *w, GdkDragContext *context, int x, int y, GtkSelectionData *selection,
                     guint info, guint time, gpointer data) {
  Shelf *s = data;
  gboolean moz = gtk_selection_data_get_target(selection) == gdk_atom_intern_static_string("text/x-moz-url");
  char **uris = moz ? moz_uris(selection) : gtk_selection_data_get_uris(selection);
  GPtrArray *held = read_list();
  GPtrArray *files = g_ptr_array_new();
  gboolean again = FALSE;
  for (char **p = uris; p && *p; p++) {
    char *path = g_filename_from_uri(*p, NULL, NULL);
    if (!path)
      continue;
    g_ptr_array_add(files, *p);
    for (guint i = 0; i < held->len && !again; i++) {
      char *other = g_filename_from_uri(g_ptr_array_index(held, i), NULL, NULL);
      again = g_strcmp0(path, other) == 0;
      g_free(other);
    }
    g_free(path);
  }
  gboolean ok = files->len > 0;
  if (ok) {
    g_ptr_array_add(files, NULL);
    report(s, "add", (char **)files->pdata);
  }
  /* FALSE: the source keeps its files. */
  gtk_drag_finish(context, ok, FALSE, time);
  if (again) {
    style(s, "flash", TRUE);
    if (s->flash)
      g_source_remove(s->flash);
    s->flash = g_timeout_add(700, unflash, s);
  }
  g_ptr_array_free(files, TRUE);
  g_ptr_array_unref(held);
  g_strfreev(uris);
}

static void begin(GtkWidget *w, GdkDragContext *context, gpointer data) {
  Shelf *s = data;
  GPtrArray *held = read_list();
  GPtrArray *files = g_ptr_array_new();
  for (guint i = 0; i < held->len; i++) {
    char *path = g_filename_from_uri(g_ptr_array_index(held, i), NULL, NULL);
    if (path && g_file_test(path, G_FILE_TEST_EXISTS))
      g_ptr_array_add(files, g_strdup(g_ptr_array_index(held, i)));
    g_free(path);
  }
  g_ptr_array_add(files, NULL);
  g_strfreev(s->drag_uris);
  s->drag_uris = (char **)g_ptr_array_free(files, FALSE);
  s->dragged = TRUE;
  s->failed = FALSE;
  g_ptr_array_unref(held);
}

static void data_get(GtkWidget *w, GdkDragContext *context, GtkSelectionData *selection, guint info, guint time,
                     gpointer data) {
  Shelf *s = data;
  if (info == 0 && s->drag_uris)
    gtk_selection_data_set_uris(selection, s->drag_uris);
  else
    gtk_selection_data_set(selection, gtk_selection_data_get_target(selection), 8, (const guchar *)"1", 1);
}

static gboolean failed(GtkWidget *w, GdkDragContext *context, GtkDragResult result, gpointer data) {
  ((Shelf *)data)->failed = TRUE;
  return FALSE;
}

static void end(GtkWidget *w, GdkDragContext *context, gpointer data) {
  Shelf *s = data;
  if (!s->failed && s->drag_uris && *s->drag_uris)
    report(s, "dragged", s->drag_uris);
}

static gboolean pressed(GtkWidget *w, GdkEventButton *event, gpointer data) {
  ((Shelf *)data)->dragged = FALSE;
  return FALSE;
}

static gboolean released(GtkWidget *w, GdkEventButton *event, gpointer data) {
  Shelf *s = data;
  if (event->button != 1 || s->dragged || !s->popup_command || event->x < 0 || event->y < 0 ||
      event->x >= gtk_widget_get_allocated_width(w) || event->y >= gtk_widget_get_allocated_height(w))
    return FALSE;
  /* The popup opens on the monitor of the clicked bar. */
  GdkMonitor *monitor = gdk_display_get_monitor_at_window(gtk_widget_get_display(w), gtk_widget_get_window(w));
  if (monitor) {
    GdkRectangle area;
    gdk_monitor_get_geometry(monitor, &area);
    char *path = g_build_filename(g_get_user_runtime_dir(), "waybar-shelf-monitor", NULL);
    char *text = g_strdup_printf("%d %d\n", area.x, area.y);
    g_file_set_contents(path, text, -1, NULL);
    g_free(text);
    g_free(path);
  }
  char *argv[] = {"/bin/sh", "-c", s->popup_command, NULL};
  spawn(argv);
  return TRUE;
}

static gboolean hover(GtkWidget *w, GdkEventCrossing *event, gpointer data) {
  Shelf *s = data;
  if (event->type == GDK_ENTER_NOTIFY)
    gtk_widget_set_state_flags(s->label, GTK_STATE_FLAG_PRELIGHT, FALSE);
  else
    gtk_widget_unset_state_flags(s->label, GTK_STATE_FLAG_PRELIGHT);
  return FALSE;
}

/* Waybar passes every value as JSON. */
static char *config_string(const wbcffi_config_entry *entries, size_t len, const char *key, const char *fallback) {
  char *value = NULL;
  for (size_t i = 0; i < len && !value; i++) {
    if (strcmp(entries[i].key, key) != 0)
      continue;
    JsonNode *node = json_from_string(entries[i].value, NULL);
    if (node && JSON_NODE_HOLDS_VALUE(node))
      value = g_strdup(json_node_get_string(node));
    if (node)
      json_node_unref(node);
  }
  return value ? value : g_strdup(fallback);
}

void *wbcffi_init(const wbcffi_init_info *info, const wbcffi_config_entry *entries, size_t len) {
  Shelf *s = g_new0(Shelf, 1);
  s->format = config_string(entries, len, "format", "{}");
  s->format_empty = config_string(entries, len, "format-empty", "");
  s->command = config_string(entries, len, "command", "waybar-shelf");
  s->popup_command = config_string(entries, len, "popup-command", NULL);

  s->area = gtk_event_box_new();
  gtk_event_box_set_visible_window(GTK_EVENT_BOX(s->area), FALSE);
  s->label = gtk_label_new(NULL);
  gtk_widget_set_name(s->label, "cffi-shelf");
  gtk_container_add(GTK_CONTAINER(s->area), s->label);
  gtk_container_add(info->get_root_widget(info->obj), s->area);

  gtk_drag_dest_set(s->area, 0, NULL, 0, GDK_ACTION_COPY);
  gtk_drag_dest_add_uri_targets(s->area);
  gtk_target_list_add(gtk_drag_dest_get_target_list(s->area), gdk_atom_intern_static_string("text/x-moz-url"), 0, 0);
  g_signal_connect(s->area, "drag-motion", G_CALLBACK(motion), s);
  g_signal_connect(s->area, "drag-leave", G_CALLBACK(leave), s);
  g_signal_connect(s->area, "drag-drop", G_CALLBACK(drop), s);
  g_signal_connect(s->area, "drag-data-received", G_CALLBACK(received), s);
  g_signal_connect(s->area, "drag-data-get", G_CALLBACK(data_get), s);
  g_signal_connect(s->area, "drag-begin", G_CALLBACK(begin), s);
  g_signal_connect(s->area, "drag-failed", G_CALLBACK(failed), s);
  g_signal_connect(s->area, "drag-end", G_CALLBACK(end), s);
  gtk_widget_add_events(s->area, GDK_BUTTON_PRESS_MASK | GDK_BUTTON_RELEASE_MASK | GDK_ENTER_NOTIFY_MASK |
                                     GDK_LEAVE_NOTIFY_MASK);
  g_signal_connect(s->area, "button-press-event", G_CALLBACK(pressed), s);
  g_signal_connect(s->area, "button-release-event", G_CALLBACK(released), s);
  g_signal_connect(s->area, "enter-notify-event", G_CALLBACK(hover), s);
  g_signal_connect(s->area, "leave-notify-event", G_CALLBACK(hover), s);

  char *dir = state_dir();
  g_mkdir_with_parents(dir, 0700);
  GFile *file = g_file_new_for_path(dir);
  s->monitor = g_file_monitor_directory(file, G_FILE_MONITOR_NONE, NULL, NULL);
  if (s->monitor)
    g_signal_connect(s->monitor, "changed", G_CALLBACK(changed), s);
  g_object_unref(file);
  g_free(dir);

  refresh(s);
  gtk_widget_show_all(s->area);
  return s;
}

void wbcffi_deinit(void *instance) {
  Shelf *s = instance;
  if (s->flash)
    g_source_remove(s->flash);
  if (s->monitor) {
    g_file_monitor_cancel(s->monitor);
    g_object_unref(s->monitor);
  }
  g_strfreev(s->drag_uris);
  g_free(s->format);
  g_free(s->format_empty);
  g_free(s->command);
  g_free(s->popup_command);
  g_free(s);
}
