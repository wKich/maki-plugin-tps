# maki-plugin-tps

Shows the latest response's output speed in the [maki](https://maki.sh) status bar.

![maki showing a TPS segment in the status bar](screenshot.png)

The status bar gets a per-session `[112.9 tps]` segment, updated after each response:

- **TPS** = output tokens (including thinking) / response generation time.
- On hosts without per-response timing it falls back to the turn duration, excluding tool execution time.

## Install

Add the package to `~/.config/maki/init.lua`:

```lua
maki.pack.add({
  "https://github.com/wKich/maki-plugin-tps",
})
```

Restart maki, confirm the install, and approve the requested `session_read` permission. The plugin only reads event metadata, not conversation content; the permission is needed so turn events arrive without host warnings.

Requires maki `0.7.4` or newer.

### Manual install

Clone or symlink the repo into `<maki-data>/site/pack/local/start/maki-plugin-tps/`, for example:

```sh
ln -s "$PWD/maki-plugin-tps" ~/.local/share/maki/site/pack/local/start/maki-plugin-tps
```

Run `/reload` after installing.
