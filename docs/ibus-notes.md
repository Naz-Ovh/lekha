# IBus 1.5.34 research notes

Quotes are from `ref/ibus` (tag 1.5.34); paths are relative to it. "NOT FOUND" means no evidence in this tree.

## 1. Launch

- Engines are spawned from the component `<exec>` string, parsed as shell words; the daemon appends no arguments.
  > `bus/component.c:356-375` — `g_shell_parse_argv (ibus_component_get_exec (component->component), &argc, &argv, &error)` then `g_spawn_async (NULL, argv, NULL, flags, NULL, NULL, &(component->pid), &error)`
- The child inherits the daemon's environment (`envp == NULL`). No environment variable is set for it; stdout/stderr go to `/dev/null` unless the daemon is verbose.
  > `bus/component.c:368-372` — `if (!verbose) flags |= G_SPAWN_STDOUT_TO_DEV_NULL | G_SPAWN_STDERR_TO_DEV_NULL; ... g_spawn_async (NULL, argv, NULL, flags, NULL, NULL, ...)`
- `IBUS_ADDRESS` is NOT passed by the daemon (NOT FOUND any `setenv("IBUS_ADDRESS", ...)` in `bus/` or `src/`). It only reads `IBUS_ADDRESS` (from inherited env) or the address file, and writes the file.
  > `src/ibusshare.c:239-241` — `address = g_strdup (g_getenv ("IBUS_ADDRESS")); if (address) return address;`
  > `src/ibusshare.c:306-314` — `fprintf (pf, "# ... IBUS_ADDRESS=%s\n" "IBUS_DAEMON_PID=%ld\n", address, (glong) getpid ());`
- `--ibus` is not appended automatically (NOT FOUND); it is only shown inside a sample command line string, so args must be in `<exec>` itself.
  > `src/ibuscomponent.h:135-138` — `"command_line", "/usr/libexec/ibus-engine-foo --ibus"`
- A component is started lazily when an engine proxy is created without a ready factory, or when engines are preloaded.
  > `bus/engineproxy.c:1065-1083` — `if (data->factory == NULL) { ... bus_component_start (data->component, g_verbose); }`
  > `bus/ibusimpl.c:1956-1958` — `bus_component_start ((BusComponent *) g_ptr_array_index (array, j), g_verbose);`
- Separately, `<engines exec="...">` is executed synchronously at XML parse time to read an `<engines>` XML list from stdout; it is not the engine launch.
  > `src/ibuscomponent.c:614-625` — `if (g_strcmp0 (*p, "exec") == 0) { exec = *(p + 1); ... } if (g_spawn_command_line_sync (exec, &output, &errput, NULL, &error)) { engines_node = ibus_xml_parse_buffer (output);`

## 2. Bus address

### `ibus_get_socket_path()`

- Defaults: `hostname = "unix"`, `displaynumber = "0"`, `is_wayland = FALSE`. `IBUS_ADDRESS_FILE` overrides the path and returns immediately.
  > `src/ibusshare.c:135-145` — `gchar *hostname = "unix"; gchar *displaynumber = "0"; gboolean is_wayland = FALSE; path = g_strdup (g_getenv ("IBUS_ADDRESS_FILE")); if (path != NULL) { return path; }`
- If `ibus_set_display()` set `_display`, use it; else read `WAYLAND_DISPLAY`; only if unset read `DISPLAY`.
  > `src/ibusshare.c:147-156` — `if (_display == NULL) { display = g_strdup (g_getenv ("WAYLAND_DISPLAY")); if (display) is_wayland = TRUE; else display = g_strdup (g_getenv ("DISPLAY")); } else { display = g_strdup (_display); }`
- On Wayland (`WAYLAND_DISPLAY` present, `_display` null) the display part is the whole `WAYLAND_DISPLAY` string (e.g. `wayland-0`); hostname stays `unix`.
  > `src/ibusshare.c:158-159` — `if (is_wayland) { displaynumber = display;`
- On X11 display: hostname is before `:`, displaynumber after `:`; `.screen` is cut off and ignored; empty hostname becomes `unix`.
  > `src/ibusshare.c:161-182` — `for (; *p != ':' && *p != '\0'; p++); if (*p == ':') { *p = '\0'; p++; displaynumber = p; } for (; *p != '.' && *p != '\0'; p++); if (*p == '.') { *p = '\0'; p++; } ... if (hostname[0] == '\0') hostname = "unix";`
- File name is `machine-id-hostname-displaynumber`, placed under `g_get_user_config_dir()/ibus/bus/`.
  > `src/ibusshare.c:184-198` — `p = g_strdup_printf ("%s-%s-%s", ibus_get_local_machine_id (), hostname, displaynumber); ... path = g_build_filename (g_get_user_config_dir (), "ibus", "bus", p, NULL);`
  > `src/ibusshare.h:228` — `Socket file under ~/.config/ibus/bus/`
- Machine id: `/var/lib/dbus/machine-id`, else `/etc/machine-id`, stripped; fallback literal `machine-id`.
  > `src/ibusshare.c:53-65` — `g_file_get_contents ("/var/lib/dbus/machine-id", &machine_id, NULL, &error) && g_file_get_contents ("/etc/machine-id", ... ) { machine_id = "machine-id"; } else { g_strstrip (machine_id); }`

### `ibus_get_address()` and the address file

- First return `IBUS_ADDRESS` from env; else open `ibus_get_socket_path()` read-only.
  > `src/ibusshare.c:238-246` — `address = g_strdup (g_getenv ("IBUS_ADDRESS")); if (address) return address; pf = fopen (ibus_get_socket_path (), "r"); if (pf == NULL) return NULL;`
- Skip `#` lines; parse `IBUS_ADDRESS=` (strip newline) and `IBUS_DAEMON_PID=` (`atoi`); after close return NULL if `pid == -1 || kill(pid, 0) != 0`, else the address.
  > `src/ibusshare.c:254-279` — `if (p[0] == '#') continue; if (strncmp (p, "IBUS_ADDRESS=", ...) == 0) { ... address = g_strdup (head); } if (strncmp (p, "IBUS_DAEMON_PID=", ...) == 0) { pid = atoi(...); } ... if (pid == -1 || kill (pid, 0) != 0) return NULL; return address;`
- Address file format written by daemon (mkdir 0700, unlink old):
  > `src/ibusshare.c:291-314` — `g_mkdir_with_parents (path, 0700) ... g_unlink (ibus_get_socket_path ()) ... fprintf (pf, "# This file is created by ibus-daemon, please do not modify it.\n" ... "IBUS_ADDRESS=%s\n" "IBUS_DAEMON_PID=%ld\n", address, (glong) getpid ());`

## 3. Registration

- Daemon owns `org.freedesktop.IBus` on the session bus.
  > `src/ibusshare.h:47` — `#define IBUS_SERVICE_IBUS "org.freedesktop.IBus"`
  > `bus/server.c:336-338` — `g_bus_own_name (G_BUS_TYPE_SESSION, IBUS_SERVICE_IBUS, G_BUS_NAME_OWNER_FLAGS_NONE, ...)`
- Engine connects with `g_dbus_connection_new_for_address_sync` and flags `AUTHENTICATION_CLIENT | MESSAGE_BUS_CONNECTION`. GDBus sends `Hello` itself.
  > `src/ibusbus.c:552-556` — `g_dbus_connection_new_for_address_sync (bus_address, G_DBUS_CONNECTION_FLAGS_AUTHENTICATION_CLIENT | G_DBUS_CONNECTION_FLAGS_MESSAGE_BUS_CONNECTION, NULL, NULL, NULL)`
  > `src/ibusbus.c:1276-1278` — `/* gdbus connection will say hello by self. */ ... g_dbus_connection_get_unique_name (bus->priv->connection);`
- Yes: the engine must `RequestName` the component's `<name>` (example: `org.freedesktop.IBus.Simple`) with `REPLACE_EXISTING | ALLOW_REPLACEMENT`, and fails if reply is 0.
  > `engine/main.vala:98-106` — `uint flags = IBus.BusNameFlag.REPLACE_EXISTING | IBus.BusNameFlag.ALLOW_REPLACEMENT; uint retval = bus.request_name("org.freedesktop.IBus.Simple", flags); if (retval == 0) return 1;`
  > `engine/simple.xml.in:3-5` — `<name>org.freedesktop.IBus.Simple</name> ... <exec>@libexecdir@/ibus-engine-simple</exec>`
  > `src/ibusbus.c:1292-1298` — `ibus_bus_call_sync (bus, DBUS_SERVICE_DBUS, DBUS_PATH_DBUS, DBUS_INTERFACE_DBUS, "RequestName", g_variant_new ("(su)", name, flags), G_VARIANT_TYPE ("(u)"))`
  > `src/ibustypes.h:166-168` — `ALLOW_REPLACEMENT = (1 << 0), REPLACE_EXISTING = (1 << 1), DO_NOT_QUEUE = (1 << 2)`
- The daemon notices the component name via `NameOwnerChanged`, looks up the component by `<name>`, gets the new owner's connection, and creates a factory proxy there.
  > `bus/ibusimpl.c:2390-2417` — `component = bus_ibus_impl_lookup_component_by_name (ibus, name); ... BusConnection *connection = bus_dbus_impl_get_connection_by_name (BUS_DEFAULT_DBUS, new_name); ... factory = bus_factory_proxy_new (connection); ... bus_component_set_factory (component, factory);`
- Expected Factory object: path `/org/freedesktop/IBus/Factory`, interface `org.freedesktop.IBus.Factory`, on that connection. The engine also exports base `org.freedesktop.IBus.Service` (`Destroy`).
  > `bus/factoryproxy.c:69-76` — `"g-object-path", IBUS_PATH_FACTORY, "g-interface-name", IBUS_INTERFACE_FACTORY, "g-connection", bus_connection_get_dbus_connection (connection)`
  > `src/ibusshare.h:105` — `#define IBUS_PATH_FACTORY "/org/freedesktop/IBus/Factory"`
  > `src/ibusshare.h:171` — `#define IBUS_INTERFACE_FACTORY "org.freedesktop.IBus.Factory"`
  > `src/ibusfactory.c:353-356` — `g_object_new (IBUS_TYPE_FACTORY, "object-path", IBUS_PATH_FACTORY, "connection", connection, NULL)`
  > `src/ibusservice.c:198-203` — `<interface name='org.freedesktop.IBus.Service'> <method name='Destroy' />`
- Engine objects are expected at the object path returned by `CreateEngine`, with interface `org.freedesktop.IBus.Engine`.
  > `bus/engineproxy.c:793-803` — `g_initable_new (BUS_TYPE_ENGINE_PROXY, NULL, NULL, "desc", desc, "g-connection", connection, "g-interface-name", IBUS_INTERFACE_ENGINE, "g-object-path", path, ...)`
  > `src/ibusshare.h:178` — `#define IBUS_INTERFACE_ENGINE "org.freedesktop.IBus.Engine"`
- A daemon `RegisterComponent` method exists for runtime registration, but the reference engine does not call it (NOT FOUND in `engine/main.vala`).
  > `bus/ibusimpl.c:1362-1375` — `Implement the "RegisterComponent" method call of the org.freedesktop.IBus interface. ... ibus_serializable_deserialize (variant)`

## 4. Factory

- Interface `org.freedesktop.IBus.Factory`; full XML:
  > `src/ibusfactory.c:92-100` — `"<node><interface name='org.freedesktop.IBus.Factory'><method name='CreateEngine'><arg direction='in' type='s' name='name' /><arg direction='out' type='o' /></method></interface></node>"`
- `CreateEngine` takes `s` (engine name) and returns `o` (object path). Unknown engine -> D-Bus error `G_DBUS_ERROR_FAILED`, `"Cannot find engine %s"`.
  > `src/ibusfactory.c:258-293` — `g_variant_get (parameters, "(&s)", &engine_name); ... g_dbus_method_invocation_return_value (invocation, g_variant_new ("(o)", object_path)); ... g_dbus_method_invocation_return_error (..., G_DBUS_ERROR_FAILED, "Cannot find engine %s", engine_name);`
- Object path is the factory's choice: default `ibus_factory_real_create_engine` uses `/org/freedesktop/IBus/Engine/%d` with `++id`; the reference engine uses `/org/freedesktop/IBus/engine/simple/%d`.
  > `src/ibusfactory.c:115-120` — `object_path = g_strdup_printf ("/org/freedesktop/IBus/Engine/%d", ++factory->priv->id);`
  > `engine/main.vala:48-58` — `int id = 0; ... const string path = "/org/freedesktop/IBus/engine/simple/%d"; ... path.printf(++id)`
- Daemon calls `CreateEngine` with `g_variant_new ("(s)", ...)` and reads the reply with `g_variant_get (retval, "(o)", &object_path)`.
  > `bus/factoryproxy.c:95-117` — `g_dbus_proxy_call ((GDBusProxy *) factory, "CreateEngine", g_variant_new ("(s)", ibus_engine_desc_get_name (desc)), ...)` ... `g_variant_get (retval, "(o)", &object_path);`

## 5. Engine interface: `org.freedesktop.IBus.Engine`

Verbatim introspection XML (`src/ibusengine.c:207-319`, C string literals joined). The duplicate `FocusIn` at source lines 247 and 252 is literal.

```xml
<node>
  <interface name='org.freedesktop.IBus.Engine'>
    <method name='ProcessKeyEvent'>
      <arg direction='in'  type='u' name='keyval' />
      <arg direction='in'  type='u' name='keycode' />
      <arg direction='in'  type='u' name='state' />
      <arg direction='out' type='b' />
    </method>
    <method name='SetCursorLocation'>
      <arg direction='in'  type='i' name='x' />
      <arg direction='in'  type='i' name='y' />
      <arg direction='in'  type='i' name='w' />
      <arg direction='in'  type='i' name='h' />
    </method>
    <method name='ProcessHandWritingEvent'>
      <arg direction='in'  type='ad' name='coordinates' />
    </method>
    <method name='CancelHandWriting'>
      <arg direction='in'  type='u' name='n_strokes' />
    </method>
    <method name='SetCapabilities'>
      <arg direction='in'  type='u' name='caps' />
    </method>
    <method name='PropertyActivate'>
      <arg direction='in'  type='s' name='name' />
      <arg direction='in'  type='u' name='state' />
    </method>
    <method name='PropertyShow'>
      <arg direction='in'  type='s' name='name' />
    </method>
    <method name='PropertyHide'>
      <arg direction='in'  type='s' name='name' />
    </method>
    <method name='CandidateClicked'>
      <arg direction='in'  type='u' name='index' />
      <arg direction='in'  type='u' name='button' />
      <arg direction='in'  type='u' name='state' />
    </method>
    <method name='FocusIn' />
    <method name='FocusInId'>
      <arg direction='in'  type='s' name='object_path' />
      <arg direction='in'  type='s' name='client' />
    </method>
    <method name='FocusIn' />
    <method name='FocusOut' />
    <method name='FocusOutId'>
      <arg direction='in'  type='s' name='object_path' />
    </method>
    <method name='Reset' />
    <method name='Enable' />
    <method name='Disable' />
    <method name='PageUp' />
    <method name='PageDown' />
    <method name='CursorUp' />
    <method name='CursorDown' />
    <method name='SetSurroundingText'>
      <arg direction='in'  type='v' name='text' />
      <arg direction='in'  type='u' name='cursor_pos' />
      <arg direction='in'  type='u' name='anchor_pos' />
    </method>
    <method name='PanelExtensionReceived'>
      <arg direction='in'  type='v' name='event' />
    </method>
    <method name='PanelExtensionRegisterKeys'>
      <arg direction='in'  type='v' name='data' />
    </method>
    <signal name='CommitText'>
      <arg type='v' name='text' />
    </signal>
    <signal name='UpdatePreeditText'>
      <arg type='v' name='text' />
      <arg type='u' name='cursor_pos' />
      <arg type='b' name='visible' />
      <arg type='u' name='mode' />
    </signal>
    <signal name='UpdateAuxiliaryText'>
      <arg type='v' name='text' />
      <arg type='b' name='visible' />
    </signal>
    <signal name='UpdateLookupTable'>
      <arg type='v' name='table' />
      <arg type='b' name='visible' />
    </signal>
    <signal name='RegisterProperties'>
      <arg type='v' name='props' />
    </signal>
    <signal name='UpdateProperty'>
      <arg type='v' name='prop' />
    </signal>
    <signal name='ForwardKeyEvent'>
      <arg type='u' name='keyval' />
      <arg type='u' name='keycode' />
      <arg type='u' name='state' />
    </signal>
    <signal name='PanelExtension'>
      <arg type='v' name='data' />
    </signal>
    <signal name='SendMessage'>
      <arg type='v' name='message' />
      <annotation name='org.gtk.GDBus.Since'
          value='1.5.33' />
      <annotation name='org.gtk.GDBus.DocString'
          value='Stability: Unstable' />
    </signal>
    <property name='ContentType' type='(uu)' access='write' />
    <property name='FocusId' type='(b)' access='read' />
    <property name='ActiveSurroundingText' type='(b)' access='read' />
  </interface>
</node>
```

## 6. Serializable wire format

- Each object is a tuple: first field is its GType name as `s`; base class then appends `a{sv}` attachments as second field.
  > `src/ibusserializable.c:274-281` — `g_variant_builder_init (&builder, G_VARIANT_TYPE_TUPLE); g_variant_builder_add (&builder, "s", g_type_name (G_OBJECT_TYPE (object))); ... return g_variant_builder_end (&builder);`
  > `src/ibusserializable.c:151-162` — `g_variant_builder_init (&array, G_VARIANT_TYPE ("a{sv}")); ... g_variant_builder_add (builder, "a{sv}", &array);`
- Exact tuple signatures inside their `v` wrapper (field order from serializer):

| Type | Signature | Fields |
|---|---|---|
| `IBusAttribute` | `(sa{sv}uuuu)` | `s` type `"IBusAttribute"`, `a{sv}` attachments, `u` type, `u` value, `u` start_index, `u` end_index |
| `IBusAttrList` | `(sa{sv}av)` | `s` type `"IBusAttrList"`, `a{sv}` attachments, `av` attributes (each `v` wraps an `IBusAttribute` tuple) |
| `IBusText` | `(sa{sv}sv)` | `s` type `"IBusText"`, `a{sv}` attachments, `s` text, `v` attrs (wraps an `IBusAttrList` tuple) |
| `IBusLookupTable` | `(sa{sv}uubbiavav)` | `s` type `"IBusLookupTable"`, `a{sv}` attachments, `u` page_size, `u` cursor_pos, `b` cursor_visible, `b` round, `i` orientation, `av` candidates, `av` labels |

```
TEXT_SIG     = "(sa{sv}sv)"
ATTRLIST_SIG = "(sa{sv}av)"
ATTR_SIG     = "(sa{sv}uuuu)"
TABLE_SIG    = "(sa{sv}uubbiavav)"
```

- Evidence:
  > `src/ibustext.c:81-99` — parent serialize, `g_variant_builder_add (builder, "s", text->text);`, then `g_variant_builder_open (builder, G_VARIANT_TYPE_VARIANT); ... serialize (text->attrs) ...`
  > `src/ibusattrlist.c:84-103` — parent serialize, `G_VARIANT_TYPE ("av")`, each element `G_VARIANT_TYPE_VARIANT` + serialized attr, `g_variant_builder_add (builder, "av", &array);`
  > `src/ibusattribute.c:61-67` — parent serialize, then `"u"` `type`, `"u"` `value`, `"u"` `start_index`, `"u"` `end_index`
  > `src/ibuslookuptable.c:90-133` — parent serialize, `"u"` page_size, `"u"` cursor_pos, `"b"` cursor_visible, `"b"` round, `"i"` orientation, `av` candidates (variant-wrapped `IBusText`), `av` labels (variant-wrapped `IBusText`)
  > `src/ibuslookuptable.c:149-168` — matching `g_variant_get_child` order: `"u","u","b","b","i","av","av"`
- A signal argument `v` wraps the serialized tuple: `g_variant_new ("(v)", variant)` for `CommitText`, `g_variant_new ("(vubu)", ...)` for `UpdatePreeditText`, `g_variant_new ("(vb)", ...)` for `UpdateLookupTable`.
  > `src/ibusengine.c:1988-1994` — `GVariant *variant = ibus_serializable_serialize (...); ... g_variant_new ("(v)", variant)`
  > `src/ibusengine.c:2018-2025` — `g_variant_new ("(vubu)", variant, cursor_pos, visible, mode)`
  > `src/ibusengine.c:2055-2058` — `g_variant_new ("(vb)", variant, visible)`
- `IBusText` with no attributes still serializes an empty `IBusAttrList` in its `v` field.
  > `src/ibustext.c:87-98` — `if (text->attrs == NULL) { text->attrs = ibus_attr_list_new (); g_object_ref_sink (text->attrs); } ... g_variant_builder_open (builder, G_VARIANT_TYPE_VARIANT); ... serialize (text->attrs)`

## 7. Component XML and scanned directories

- Root must be `<component>`. Recognized children: `name`, `description`, `version`, `license`, `author`, `homepage`, `exec`, `textdomain`, `engines`, `observed-paths`; unknown ones warn. `<exec>` stores the command line (`command-line`/`exec` property).
  > `src/ibuscomponent.c:553-555` — `if (G_UNLIKELY (g_strcmp0 (node->name, "component") != 0)) { return FALSE; }`
  > `src/ibuscomponent.c:570-591` — `PARSE_ENTRY_1 (name); ... PARSE_ENTRY_1 (exec); ... PARSE_ENTRY_1 (textdomain); ... if (g_strcmp0 (sub_node->name, "engines") == 0) ... if (... "observed-paths" ...) ... g_warning ("<component> element contains invalidate element <%s>", ...)`
  > `src/ibuscomponent.c:197-203` — property `"command-line"` described as `"The exec path of component"`
- Required fields: the constructor asserts `name`; the XML file parser itself only parses present children and does not assert a required subset.
  > `src/ibuscomponent.c:744-745` — `/* name is required. Other properties are set in class_init by default. */ g_assert (priv->name);`
  > `src/ibuscomponent.c:788-789` — `component = g_object_new (IBUS_TYPE_COMPONENT, NULL); retval = ibus_component_parse_xml_node (component, node, TRUE);`
- `<engines>` holds `<engine>` children parsed by the engine descriptor parser. If `<engines exec="...">` is present, that command is run synchronously and its stdout parsed as `<engines>` XML, replacing the child list.
  > `src/ibuscomponent.c:614-631` — `if (g_strcmp0 (*p, "exec") == 0) { exec = *(p + 1); ... } if (g_spawn_command_line_sync (exec, ...)) { engines_node = ibus_xml_parse_buffer (output); ... if (g_strcmp0 (engines_node->name, "engines") == 0) { node = engines_node; } }`
  > `src/ibuscomponent.c:646-653` — `engine = ibus_engine_desc_new_from_xml_node ((XMLNode *)pl->data); ... ibus_component_add_engine (component, engine);`
- `<engine>` fields parsed: `name`, `longname`, `description`, `language`, `license`, `author`, `icon`, `layout`, `layout_variant`, `layout_option`, `hotkeys`, `symbol`, `setup`, `version`, `textdomain`, `icon_prop_key`, plus `rank` via `atoi`. Unknown warns.
  > `src/ibusenginedesc.c:724-746` — `PARSE_ENTRY_1(name); ... PARSE_ENTRY_1(icon_prop_key); ... if (g_strcmp0 (sub_node->name , "rank") == 0) { desc->priv->rank = atoi (sub_node->text); ... } g_warning ("<engines> element contains invalidate element <%s>", ...)`
- Engine descriptor constructor asserts `name` and relies on property defaults for strings (e.g. icon `ibus-engine`, layout `us`); XML parsing uses `g_object_new` without those asserts.
  > `src/ibusenginedesc.c:812-813` — `/* name is required. Other properties are set in class_init by default. */ g_assert (desc->priv->name);`
  > `src/ibusenginedesc.c:844-851` — `desc = g_object_new (IBUS_TYPE_ENGINE_DESC, NULL); if (!ibus_engine_desc_parse_xml_node (desc, node)) ...`
  > `src/ibusenginedesc.c:204-208` — `g_param_spec_string ("icon", ..., "ibus-engine", ...)`
  > `src/ibusenginedesc.c:217-221` — `g_param_spec_string ("layout", ..., "us", ...)`
- Example component XML (`<name>`, `<exec>`, `<engines><engine>...`):
  > `engine/simple.xml.in:2-22` — `<component><name>org.freedesktop.IBus.Simple</name> ... <exec>@libexecdir@/ibus-engine-simple</exec> ... <engines><engine><name>xkb:al::sqi</name> ... <layout>al</layout><longname>Albanian</longname> ...`
- Component directories: `IBUS_COMPONENT_PATH` (colon-separated) replaces the default; otherwise only `IBUS_DATA_DIR/component` is scanned. The per-user data dir block is `#if 0`, so no per-user directory exists in 1.5.34 (NOT FOUND any other scan path).
  > `src/ibusregistry.c:262-288` — `envstr = g_getenv ("IBUS_COMPONENT_PATH"); if (envstr) { gchar **dirs = g_strsplit (envstr, G_SEARCHPATH_SEPARATOR_S, 0); ... } else { dirname = g_build_filename (IBUS_DATA_DIR, "component", NULL); ... #if 0 dirname = g_build_filename (g_get_user_data_dir (), "ibus", "component", NULL); ... #endif }`
  > `src/Makefile.am:50` — `-DIBUS_DATA_DIR=\"$(pkgdatadir)\"`
  > `tools/ibus.1.in:100-103` — `/usr/share/ibus/component`, `IBUS_COMPONENT_PATH` custom dirs separated by `':'`
  > `src/ibusregistry.h:102-105` — `Read all XML files in a IBus component directory (typically /usr/share/ibus/component/ *.xml) ... IBUS_COMPONENT_PATH ...`
- Only files ending in `.xml` are loaded from a scanned directory.
  > `src/ibusregistry.c:569-574` — `if (g_strcmp0 (MAX (filename, filename + size - 4), ".xml") != 0) continue; ... component = ibus_component_new_from_file (path);`
- Cache paths: user `g_get_user_cache_dir()/ibus/bus/registry`, system `IBUS_CACHE_DIR/bus/registry`.
  > `src/ibusregistry.c:300-306` — `if (is_user) { filename = g_build_filename (g_get_user_cache_dir (), "ibus", "bus", "registry", NULL); } else { filename = g_build_filename (IBUS_CACHE_DIR, "bus", "registry", NULL); }`

## 8. ProcessKeyEvent

- D-Bus format: in `u keyval`, `u keycode`, `u state`; out `b`.
  > `src/ibusengine.c:211-216` — `<method name='ProcessKeyEvent'><arg direction='in' type='u' name='keyval' /><arg direction='in' type='u' name='keycode' /><arg direction='in' type='u' name='state' /><arg direction='out' type='b' /></method>`
- Daemon calls it with `g_variant_new ("(uuu)", keyval, keycode, state)`. If `use_sys_layout` is false and keycode nonzero it may replace keyval using its keymap first.
  > `bus/engineproxy.c:1141-1159` — `if (keycode != 0 && ... FALSE) { ... keyval = t; } g_dbus_proxy_call ((GDBusProxy *)engine, "ProcessKeyEvent", g_variant_new ("(uuu)", keyval, keycode, state), ...)`
- State bits (`src/ibustypes.h:70-99`):
  > `IBUS_SHIFT_MASK = 1 << 0` (1), `IBUS_CONTROL_MASK = 1 << 2` (4), `IBUS_MOD1_MASK = 1 << 3` (8), `IBUS_MOD4_MASK = 1 << 6` (64), `IBUS_MOD5_MASK = 1 << 7` (128), `IBUS_SUPER_MASK = 1 << 26` (0x04000000), `IBUS_RELEASE_MASK = 1 << 30` (0x40000000), `IBUS_MODIFIER_MASK = 0x5f001fff`.
  > `src/ibustypes.h:43-62` — Shift; Control; Mod1 (Usually Alt_L, Alt_R, Meta_L); Mod4 (Usually Super_L, Hyper_L); Mod5 (ISO_Level3_Shift, Mode_switch); Super; Release descriptions.
  > `bus/ibusimpl.c:2574-2582` — `Alt_L/Alt_R -> IBUS_MOD1_MASK`, `Super_L/Super_R -> IBUS_MOD4_MASK`
- Boolean reply: `TRUE` = key event processed/handled by the engine, `FALSE` = not processed (name `handled` in InputContext XML).
  > `src/ibusengine.c:436` — `Returns: %TRUE for successfully process the key; %FALSE otherwise.`
  > `bus/inputcontext.c:276-280` — `ProcessKeyEvent ... <arg direction='out' type='b' name='handled' />`
  > `src/ibusengine.c:1322-1337` — `g_variant_get (parameters, "(uuu)", &keyval, &keycode, &state); g_signal_emit (... PROCESS_KEY_EVENT ... &retval); if (!retval) retval = ibus_engine_filter_key_event (...); g_dbus_method_invocation_return_value (invocation, g_variant_new ("(b)", retval));`
- Release is bit `IBUS_RELEASE_MASK`; the engine's extension filter returns FALSE immediately on release.
  > `src/ibusengine.c:1124-1125` — `if ((state & IBUS_RELEASE_MASK) != 0) return FALSE;`

## 9. Preedit

- `UpdatePreeditText` args: `v text` (variant-wrapped `IBusText`), `u cursor_pos`, `b visible`, `u mode`; emitted as tuple `(vubu)`.
  > `src/ibusengine.c:279-284` — `<signal name='UpdatePreeditText'><arg type='v' name='text' /><arg type='u' name='cursor_pos' /><arg type='b' name='visible' /><arg type='u' name='mode' /></signal>`
  > `src/ibusengine.c:2018-2025` — `GVariant *variant = ibus_serializable_serialize (...); ... g_variant_new ("(vubu)", variant, cursor_pos, visible, mode)`
- Modes: `IBUS_ENGINE_PREEDIT_CLEAR = 0`, `IBUS_ENGINE_PREEDIT_COMMIT = 1`; described as commit mode when focus is lost.
  > `src/ibustypes.h:131-140` — `@IBUS_ENGINE_PREEDIT_CLEAR: pre-edit text is cleared. @IBUS_ENGINE_PREEDIT_COMMIT: pre-edit text is committed. Pre-edit commit mode when the focus is lost. ... CLEAR = 0, COMMIT = 1`
- `ibus_engine_update_preedit_text()` always uses `CLEAR`; use `_with_mode` for `COMMIT`.
  > `src/ibusengine.c:1998-2004` — `ibus_engine_update_preedit_text_with_mode (engine, text, cursor_pos, visible, IBUS_ENGINE_PREEDIT_CLEAR);`
- On focus-out daemon clears preedit, and if it was visible with mode `COMMIT` commits the preedit text; `CLEAR` only clears.
  > `bus/inputcontext.c:2008-2016` — `preedit_text = g_object_ref (context->preedit_text); ... bus_input_context_update_preedit_text (context, text_empty, 0, FALSE, IBUS_ENGINE_PREEDIT_CLEAR, TRUE); if (preedit_visible && preedit_mode == IBUS_ENGINE_PREEDIT_COMMIT) { bus_input_context_commit_text (context, preedit_text); }`
- Engine signal is `(vubu)`; InputContext to apps has `UpdatePreeditText` `(vub)` and `UpdatePreeditTextWithMode` `(vubu)`.
  > `bus/inputcontext.c:331-341` — `<signal name='UpdatePreeditText'><arg type='v' name='text' /><arg type='u' name='cursor_pos' /><arg type='b' name='visible' /></signal><signal name='UpdatePreeditTextWithMode'>...<arg type='u' name='mode' /></signal>`

## 10. Orientation and custom labels

- Orientations: `IBUS_ORIENTATION_HORIZONTAL = 0`, `IBUS_ORIENTATION_VERTICAL = 1`, `IBUS_ORIENTATION_SYSTEM = 2`.
  > `src/ibustypes.h:150-154` — `IBUS_ORIENTATION_HORIZONTAL = 0, IBUS_ORIENTATION_VERTICAL = 1, IBUS_ORIENTATION_SYSTEM = 2`
- New tables default to `SYSTEM`; setter accepts only those three values; wire type is signed `i`.
  > `src/ibuslookuptable.c:234` — `table->orientation = IBUS_ORIENTATION_SYSTEM;`
  > `src/ibuslookuptable.c:413-415` — `g_assert (orientation == IBUS_ORIENTATION_HORIZONTAL || orientation == IBUS_ORIENTATION_VERTICAL || orientation == IBUS_ORIENTATION_SYSTEM);`
  > `src/ibuslookuptable.c:99` — `g_variant_builder_add (builder, "i", table->orientation);`
- Custom labels are `IBusLookupTable.labels`: an `av` array of variant-wrapped `IBusText` entries, appended/set with `ibus_lookup_table_append_label()` / `set_label()`. Default is described as `1, 2, 3, 4 ...`, overridable (e.g. `"0"`…`"9"` as separate `IBusText` strings).
  > `src/ibuslookuptable.h:79-85` — `@labels: Candidate labels which identify individual candidates in the same page. Default is 1, 2, 3, 4 ... Developers of these input methods should change the labels with ibus_lookup_table_append_label().`
  > `src/ibuslookuptable.c:271-299` — `append_label` appends `IBusText *` to `table->labels`; `set_label` grows to `index + 1` and assigns the `IBusText *`.
  > `src/ibuslookuptable.c:120-133` — `/* append labels */ g_variant_builder_init (&array, G_VARIANT_TYPE ("av")); for (...) { IBusText *text = ibus_lookup_table_get_label (table, i); ... g_variant_builder_open (&array, G_VARIANT_TYPE_VARIANT); g_variant_builder_add_value (&array, ibus_serializable_serialize ((IBusSerializable *)text)); ... } g_variant_builder_add (builder, "av", &array);`
- GTK3 panel reads labels `0..page_size-1` from the table and uses up to 16; missing labels fall back to built-in `"1."`…`"9."`, `"0."`, `"a."`…`"f."` (GTK2 fallback `"1234567890abcdef"`). So custom `"0"`…`"9"` must be present in `labels` for the positions that should show them.
  > `ui/gtk3/candidatepanel.vala:350-353` — `for (uint i = 0; i < page_size; i++) { IBus.Text? label = table.get_label(i); if (label != null) labels += label; }`
  > `ui/gtk3/candidatearea.vala:38-41` — `private const string LABELS[] = { "1.", "2.", ..., "9.", "0.", "a.", ..., "f." };`
  > `ui/gtk3/candidatearea.vala:112-117` — `for (i = 0; i < int.min(16, labels.length); i++) m_labels[i].set_text(labels[i].get_text()); for (; i < 16; i++) m_labels[i].set_text(LABELS[i]);`
  > `ui/gtk2/candidatepanel.py:123-125` — `if not labels: ... set_text("%c." % ("1234567890abcdef"[i]))`
- GNOME Shell popup drawing code is not in this tree: NOT FOUND in `ref/ibus` beyond the GTK panel above.
