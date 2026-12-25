# Manual IBus install (GNOME, Wayland)

IBus 1.5.34 has **no per-user component directory** (`ref/ibus/src/ibusregistry.c:274-281` is `#if 0`), and `IBUS_COMPONENT_PATH` replaces the default directory instead of adding to it. Install the component XML into `/usr/share/ibus/component/lekha.xml` with `sudo`.

## 1. Build Lekha

```sh
just build
```

## 2. Install the component XML

Replace `@EXEC@` with the absolute path of the built `lekha` binary:

```sh
sed "s|@EXEC@|$PWD/lekha|g" install/lekha.xml.in | sudo tee /usr/share/ibus/component/lekha.xml > /dev/null
```

## 3. Restart IBus

```sh
ibus restart
```

Confirm IBus sees the engines:

```sh
ibus list-engine | grep -i lekha
```

## 4. Add the input source in GNOME Settings

1. Open **Settings → Keyboard → Input Sources**.
2. Click **Add Input Source → Bangla → Bangla (Lekha Avro)**.
3. Switch between English and Lekha with `Super+Space`.

## 5. Check logs

By default `ibus-daemon` redirects engine stderr to `/dev/null`. Run IBus in verbose mode from a terminal to see per-call logs:

```sh
ibus restart -v
```

## 6. Uninstall

```sh
sudo rm -f /usr/share/ibus/component/lekha.xml
ibus restart
```

Remove **Bangla (Lekha Avro)** in GNOME Settings if it is still listed.
