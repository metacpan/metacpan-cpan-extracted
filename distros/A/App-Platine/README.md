# Platine

Play the music of one machine, for instance a Raspberry Pi connected to loudspeakers, from the browser of a phone or of another computer.

*Platine* is the French word for a turntable. It is a small web server in Perl, which controls MPlayer or mpv.
It shows the directories as they are on the disk: there is no database, and nothing to index.

![The same page on a phone in dark mode, and on a laptop in light mode](doc/pages.png)

**Contents:** [Quick start](#quick-start) · [Using the pages](#using-the-pages) · [Settings](#settings) · [Sound](#sound) ·
[Start with the machine](#start-with-the-machine) · [Security](#security) · [Problems](#problems) · [Commands for scripts](#commands-for-scripts) · [Development](#development) · [Licence](#licence)

## Quick start

On Debian, Ubuntu or Raspberry Pi OS:

```sh
sudo apt install mplayer alsa-utils libcgi-pm-perl libhttp-server-simple-perl libmp3-info-perl ffmpeg
git clone https://github.com/pmarguinaud/platine.git
cd platine
ln -s ~/Music data                 # your music directory
bin/platine
```

Then open <http://localhost:8282/> on this machine, or `http://ADDRESS:8282/` from a phone on the same network (`hostname -I` gives the address).

- No sound, or no volume slider? The sound card must probably be chosen: see [Sound](#sound).
- Ctrl-C stops the server, and the music with it.
- `ffmpeg` is optional: it reduces the pictures, for a faster display. `mpv` can replace `mplayer`: see [MPlayer or mpv](#mplayer-or-mpv).

### Install from CPAN

Instead of `git clone`, the program can be installed with the other Perl modules; `cpanm` also installs those it needs:

```sh
sudo apt install mplayer alsa-utils ffmpeg cpanminus
cpanm App::Platine
platine --data ~/Music
```

The settings are then in `~/.config/platine/platine.conf`, the radios in `~/.config/platine/radio.txt`, and the music in `~/Music` by default. `perldoc App::Platine` is the manual.

## Using the pages

At the top of the page:

| Button | Action |
|---|---|
| Arrow up | Parent directory |
| Play, in a disc | Play the directory, or its first playlist (`.m3u`, `.m3u8`) if it has one. If it has no track, play those of its subdirectories |
| Crossed arrows | Play the directory and its subdirectories in random order |
| Antenna | Web radios |

In the list:

| Button | Action |
|---|---|
| Play, before a track | Play the directory from this track |
| Name of a track | Play this track only |
| Name of a directory | Open it |
| `+` | Add the track or the directory at the end of what is being played |

In the player:

| Button | Action |
|---|---|
| Double arrows with 10 | 10 tracks back or forward |
| Triangle with a bar | Previous or next track |
| Round arrows with 10 | 10 seconds back or forward |
| Repeat with 1, and crossed out | Repeat the current track, or stop repeating |
| Square, and bars in a disc | Stop; pause or resume |
| Loudspeaker with − or + | Volume, by steps of 5 % |
| Sliders | Position in the track, and volume |

Good to know:

- **Formats:** mp3, flac, ogg, oga, wav, wma, m4a. At most 1000 tracks are started or added at once.
- **Search:** accents and capitals do not matter. All the words must be in the path, and at least one in the name. A new file is found after five minutes at most, but is visible at once in its directory.
- **Cover:** the picture of the directory named `cover`, `folder` or `front`, otherwise the first one. A file `.icon.png` in a directory replaces its icon.
- **Radios:** one per line in `radio.txt`, the address, a space, then the name.
- **Dark or light:** the pages follow the setting of the phone or of the browser.
- **Without JavaScript**, the buttons work, but not the sliders.

## Settings

```sh
cp platine.conf.example platine.conf      # then edit it
bin/platine --show                        # settings in use
```

`platine.conf` contains lines such as `port = 8282`. Each setting is also an option of the command line, which has priority: `bin/platine --port 8080`.
After a change, restart the server.

| Setting | Default | Meaning |
|---|---|---|
| `data` | `data` * | Music directory |
| `radio` | `radio.txt` * | List of web radios |
| `player` | `mplayer` | `mplayer` or `mpv` |
| `card` | `1` | ALSA sound card, number or name |
| `mixer` | `PCM` | Volume control of this card |
| `ao` | ALSA, on `card` | Audio output, given to the player as it is: `pulse`, `null`... |
| `host` | all addresses | Address to listen on; `127.0.0.1` for this machine only |
| `port` | `8282` | Port |
| `password` | none | Password asked once to each browser |
| `shutdown` | none | Command which powers off the machine, for the page `/shutdown` |
| `charset` | `cp1251` | Character set of old names and tags, which are neither UTF-8 nor Latin 1 (`cp1251` is for Russian) |
| `cache` | `~/.cache/platine` | Reduced pictures; this directory can be deleted |
| `fifo` | `platine.fifo` * | Pipe or socket between the server and the player |
| `icon` | `lib/Platine/www` * | Directory of the icon of the browser tab |

\* at the top of the repository, next to this file. For a program installed from CPAN, see [its manual](#install-from-cpan).

### MPlayer or mpv

The pages are the same with both. mpv (0.32 or later) also shows the tags of ogg, wma and m4a files, and the title of the song when a radio gives it. To use it:

```sh
sudo apt install mpv
echo 'player = mpv' >> platine.conf
```

## Sound

Find the card, then its volume control:

```sh
aplay -l                          # card 2: CODEC [USB Audio CODEC] ...
amixer -c CODEC scontrols         # Simple mixer control 'PCM',0
```

and write them in `platine.conf`:

```
card  = CODEC
mixer = PCM
```

Prefer the **name** of the card to its number, which can change when the machine restarts.

The user who runs the server must be in the group `audio`: `sudo adduser USER audio`, then log in again.

## Start with the machine

`platine.service` is a systemd service for an ordinary user.

1. If the repository is not in `~/platine`, correct this path in `platine.service`: twice in `ExecStartPre`, once in `ExecStart`.
2. Install and start it, after stopping a server started by hand:

   ```sh
   mkdir -p ~/.config/systemd/user
   cp platine.service ~/.config/systemd/user/
   systemctl --user daemon-reload
   systemctl --user enable --now platine
   ```
3. Allow it to start without login:

   ```sh
   sudo loginctl enable-linger $USER
   ```

The service waits until the music directory exists, so the disk can be mounted later, even by hand.

| To do | Command |
|---|---|
| Is it running? | `systemctl --user status platine` |
| Restart, after a change of settings | `systemctl --user restart platine` |
| Stop, for instance before unmounting the disk | `systemctl --user stop platine` |
| Read the log | `journalctl --user -u platine` |
| Remove the automatic start | `systemctl --user disable --now platine` |

To update platine: `git pull`, then restart. If `platine.service` has changed, copy it again and run `daemon-reload` first.

## Security

Platine is made for a home network. **Do not open its port to Internet.**

- By default, it listens on all the addresses of the machine, **without password**: any person on the network can see the names of the files, play music and change the volume.
- `password = ...` asks for a password once in each browser. Then protect the file: `chmod 600 platine.conf`. The connection is not encrypted, so do not reuse an important password.
- `host = 127.0.0.1` limits the access to the machine itself.
- Only the files of the music directory can be read, and the pages of other sites cannot press the buttons.
- No page powers off the machine, unless `shutdown = /usr/bin/sudo /sbin/shutdown -h now` is in `platine.conf`. The page `/shutdown` then shows a button. The user must be allowed to run this command without password.

## Problems

| What happens | What to look at |
|---|---|
| No sound | `card` ([Sound](#sound)); the volume; the group `audio`; another program which uses the card |
| No volume slider | `card` or `mixer` is wrong: try `amixer -c CARD sget MIXER` |
| `Cannot execute mplayer` in the log | The player is not installed, or `player` names the other one |
| `Directory not found: .../data` | Create `data`, or give `data = ...` in `platine.conf` |
| The server does not start, the port is in use | Another server is running: `pgrep -af bin/platine` |
| The phone cannot open the page | Same network? Address of the machine? `host` must not be `127.0.0.1` |
| Strange letters in old names or tags | `charset` |
| A new file is not found by the search | Wait five minutes, or open its directory |

The log is on the terminal, or in `journalctl --user -u platine` for the service.

## Commands for scripts

Every button is a `POST` request, which a script can send too:

```sh
U=http://localhost:8282
curl -X POST $U/pause
curl -X POST $U/next
curl -X POST "$U/volume?level=40"                                          # per cent
curl -X POST "$U/seek?pos=90"                                              # seconds
curl -X POST -G $U/play --data-urlencode "file=Artist/Album"               # path in the music directory
curl -X POST -G $U/add  --data-urlencode "file=Artist/Album/Track.mp3"
curl $U/state                                                              # what is being played, in JSON
```

The others are `stop`, `prev`, `next10`, `prev10`, `fwrd`, `back`, `loop`, `noloop`, `plus`, `minus`, and `tune?num=0` for the first radio.
With `json=1`, an action answers with the new state. These examples are for a server without password.

## Development

| File | Role |
|---|---|
| `bin/platine`, `lib/App/Platine.pm` | The program: reads the settings, starts the server |
| `lib/Platine/Settings.pm` | Defaults, configuration file, command line |
| `lib/Platine/WebServer.pm` | Pages, actions and icons |
| `lib/Platine/Player.pm` | What the players have in common |
| `lib/Platine/Player/MPlayer.pm`, `MPV.pm` | One class for each player |
| `lib/Platine/www/` | Style, script and icon of the pages |
| `t/` | Tests |

The commands sent to MPlayer are described in its [slave mode documentation](https://mplayerhq.hu/DOCS/tech/slave.txt), those of mpv in its [manual](https://mpv.io/manual/stable/#json-ipc).

The tests use false players and a false volume control: they make no sound, and need neither MPlayer nor mpv.

```sh
prove -j2 t
```

To add a player, write a class `Platine::Player::NAME` with the methods listed at the top of `Player.pm`, add it to `%class` in this file and to the check of `player` in `Settings.pm`, then
copy `t/mpv.t` for its tests.

## Licence

Copyright (C) 2022-2027 Philippe Marguinaud

This program is free software; you can redistribute it and/or modify it under the same terms as Perl itself: either the GNU General Public License
as published by the Free Software Foundation, version 1 or any later version, or the Artistic License. See [LICENSE](LICENSE).
