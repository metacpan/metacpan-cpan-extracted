# App-mdee Project Instructions

## Overview

em·dee (mdee: Markdown, Easy on the Eyes) is a Markdown *text* viewer command implemented as a Bash script. It combines greple for syntax highlighting with nup for multi-column paged output.

**Concept:** mdee shows a `.md` file as it is written, made easier on the eyes with color; it is not a Markdown renderer and does not interpret or reformat the text. Table alignment, list-item folding, hiding markup characters (default themes), closing hashes on h3-h6 and, with `--refill`, joining the lines that a Markdown parser (CommonMark, Markdown::Perl or pandoc) finds to be one paragraph were added later for readability and are the only transformations. Keep new features within this idea: backslash escapes are shown as written, and `--no-theme` gives back the original text in color.

mdee is a previewer for the author, not a renderer for the readers: other renderers show a document to those who read it, while mdee is for the one who writes it to check it before it is published. Decide a feature by what the author needs to see: what renderers would not show as intended (emphasis by CommonMark, paragraphs by a parser) and mistakes (an image whose file is not found, `image_missing`) are made visible, not covered up; what is missing on the machine, not in the document (no `mmdr`), is not reported.

## Dependencies

| Tool | Package | Role |
|------|---------|------|
| greple | App::Greple | Regex-based syntax highlighting |
| ansifold | App::ansifold | ANSI-aware line folding (via md module) |
| ansicolumn | App::ansicolumn | Table column alignment (via md module) |
| nup | App::nup | Multi-column paged output |
| ansiecho | App::ansiecho | Color output utility |
| getoptlong.sh | Getopt::Long::Bash | Bash option parsing |
| termcolor | Getopt::EX::termcolor | Terminal luminance detection |
| - | Getopt::EX::Config | Module option handling |
| - | Command::Run | Function call wrapper for ansicolumn |

## Project Structure

- `script/mdee` - Main script (Bash) with POD documentation
- `lib/App/mdee.pm` - Perl module (version info only, generated from script/mdee)
- `lib/App/Greple/md.pm` - Greple module for Markdown syntax highlighting (bundled)
- `lib/App/Greple/md/Blocks.pm` - Paragraph positions for `refill`, from the CommonMark module, Markdown::Perl or pandoc
- `lib/App/Greple/md/Mermaid.pm` - Draws the Mermaid diagrams of the fenced code blocks (info string `mermaid`, or the class `.mermaid` in the attributes of pandoc, `{.mermaid caption="..." #fig:x}`, as pandoc-plot takes it; quoted values are not looked at) for `image_types=...:mermaid` (in the default of `--image` of mdee) with `mmdr` of mermaid-rs-renderer or `mmdc` of mermaid-cli (`mermaid_command`; `mmdc` first, for it is Mermaid itself and draws as GitHub does, which mmdr does not (judged by the author), `mmdr` when only that is found in `PATH`; a command whose name starts with `mmdr` is run as mmdr, one with `mermaidx` as mermaidx of PyPI, which runs mermaid.js in QuickJS without a browser (`-q -t -b --scale`, no file of options, one run for each diagram, the Python traceback before the error left out; its own font, DejaVu Sans, has no CJK glyphs, so it is not the default), any other as mmdc), into `mdee-mermaid-UID` of the temporary directory (`File::Spec->tmpdir`; a real directory of the user, 0700, because /tmp is shared; left for the system to clean up, and the files stay for ansi2pdf on paper) by the digest of the command, its options and the code; each diagram in a run of its own, but for mmdc, which starts a browser for each run (1.3 s for four new diagrams in one run, 6.6 s one by one), all to be drawn in one run of a Markdown file first (`draw_all`, OUT-1.png ...), and one by one only when that fails, as mmdc draws none when one has an error; while diagrams are drawn, `progress` writes a line for each step on the standard error when it is a terminal, with the seconds gone by put again on the line of the last step (`\r\e[K`): `NAME: drawing N Mermaid diagrams...`, in the run of all `I of N drawn (Ss)` as mmdc without `-q` writes ` ✅ ./out-N.png` for each (`draw_all` reads its standard output in a file, polled every tenth of a second by `$TICK` in `run`, which waits with `WNOHANG`; mmdc draws them in parallel, `-j`, half the CPUs, after starting the browser, so the count goes up at the end), and `drawing Mermaid diagram I of N...` one by one; mmdc is given the look by its options, the config of Mermaid in a file of `-c` with `useMaxWidth: false` for each type of diagram (`%MERMAID`; without it Mermaid made a wide diagram as narrow as the page of puppeteer, about 800 pixels, and its text small: 1176 pixels wide in place of 1980; the config is in the digest, so that those drawn before are drawn again; not given with `-c` of the command), and a proxy that is not there in a file of `-p` (`%PUPPETEER`), so that nothing is fetched from the network, and as `executablePath`, unless `PUPPETEER_EXECUTABLE_PATH` is set, the newest chrome-headless-shell in the cache of puppeteer (`headless_shell`: `PUPPETEER_CACHE_DIR` or `~/.cache/puppeteer`, of `$PLATFORM` (mac_arm, mac, linux_arm, linux, as puppeteer names them; none on another), any version, not only the one puppeteer was made for; 0.9 s for a new diagram through mdee against 4.3 s with Google Chrome, 2026-11-29) or else the first browser found of `@BROWSERS` (Chrome or Chromium of macOS, or in `PATH`), because puppeteer looks only for its own of its own version, which the mermaid-cli of Homebrew lacks; mmdr, having no options for them, the background in a file of `-c` and the size from `--size` multiplied as `-w`/`-H`; a diagram that cannot be drawn is not shown and is tried again the next time, and what the command wrote to the standard error then (control characters and escape sequences removed, and the stack of JavaScript of mmdc from its first `at FUNCTION (FILE)` or `FUNCTION (URL)` line; ten lines at most) goes back by `errors`; md.pm puts it below the closing fence as a note of the kind `error` (`note_lines`, see Notes below), for any command the module runs: a shadow box of ansicolumn as wide as the fold width (or the terminal) with the name of the command on its top (`--label NW=`), color label `message` (`R`), its lines joined by GS with `intact=image` as the rows of an image are; the box is drawn by `box_lines` (border, label, color, width, fill or fit, margin), a general function: the fit width is searched for, because the columns of a border depend on its style, and one column is added when the style has no space before the right border; a command not installed says nothing (`no warnings 'exec'`), and `found` checks it first (a name with a slash as a path, any other in `PATH`), so that no line of progress is written for it: the default one says nothing, and one given by `mermaid_command` (`$opt{command}` or `$COMMAND`) puts `not found` in the box of each diagram; each command is run (`run`) in a fresh directory of its own under the cache with `{}` in `.puppeteerrc.json`, so that it runs the same wherever mdee is run; the home directory is not changed, and a relative path among the arguments of `mermaid_command`, or in the environment (`PATH`, `TMPDIR`, `PUPPETEER_EXECUTABLE_PATH`), is taken from that directory, which is meant: a relative entry of `PATH` made absolute would run a command of the current directory
- `lib/App/Greple/md/widen.pm` - A function for `--begin`, a no-break space after characters that macOS terminals draw over two columns (`-t widen`)
- `t/00_compile.t` - Compile tests for both App::mdee and App::Greple::md
- `t/01_mdee.t` - mdee command integration tests
- `t/02_colorize.t` - md module colorize tests (uses t/runner)
- `t/03_nofork.t` - nofork vs fork table formatting tests
- `t/04_table_align.t` - Table alignment tests (parse_separator unit + integration)
- `t/05_table_wrap.t` - Table cell wrapping tests (sets `HOME` to an empty directory)
- `t/06_user_settings.t` - ansifold/ansicolumn rc files are not read when called from the md module
- `t/07_fold_runin.t` - fold_runin/fold_runout reach ansifold (line width with and without run-in); fold_boundary (`rabbit-hole` broken after the hyphen with `word`, not with `space`; a wrong value is an error)
- `t/08_refill_join.t` - `refill_block` unit tests (joining rules; no pandoc needed)
- `t/09_refill.t` - `refill=1` through greple: joining, folding of the joined lines, tables above them, the fences of fenced containers kept on lines of their own (not in a code block), with each available parser (skipped without one)
- `t/12_widen.t` - `App::Greple::md::widen`, alone and through `--begin`
- `t/13_begin.t` - the `--begin` option of the md module
- `t/11_quote_fold.t` - long block quote lines are folded with the quote marker repeated on the continuation lines, with and without color; a full-width space at the start of a paragraph, a quote or a list item is not an indent of the continuation lines
- `t/14_escape.t` - control characters and escape sequences of the file are removed, colors stay
- `t/15_front_matter.t` - front matter is shown as a code block (marks in place of colors), only at the top, not folded; `front_matter=0`
- `t/16_highlight.t` - the code of a fenced code block in the colors of its language (stub highlighters that know c and perl, and the languages in `MDEE_TEST_LANGUAGES`; color 31 for pandoc without a style, 36 for haddock, the default in the light mode (`$LIGHT_HIGHLIGHT`), and 35 on 40 for another style); front matter in the colors of yaml (`---`) or toml (`+++`) on the background of `code_block` with `highlight` (the colors of a highlighter are hard to read on `meta_block`), the delimiter lines in `meta_mark`, and as it was (`meta_block`) with `highlight=0`
- `t/17_table_br.t` - a `<br>` in a table cell breaks the cell (skipped with an ansicolumn that does not take U+2028 as a line break in a cell)
- `t/18_intact.t` - `intact=table` joins the lines of a formatted table into one by US, the last newline kept, and the table is not folded as text; the lines of a row (ansicolumn `--table-group`) and the header with its rule and the first row are joined by GS instead, so that a pane does not end inside them (`keep.table=head`, the default; `--keep table=...` of mdee: `none` joins nothing by GS, `row` only the lines of a row, `all` the whole table); with refill, the lines of a table that a parser reports as a paragraph are not folded
- `t/25_keep_heading.t` - `keep.heading-with=N`: the number of lines that a heading tells ansicolumn it needs (OSC 2674 `need`, `docs/plans/2026-11-20-osc-metadata-design.md`) before text, tables, images and other headings, and images made lower to be in one pane with the headings before them
- `t/19_image.t` - `image_types=png:jpeg:gif` (`Text::ANSI::Image`, `App::Greple::md::Image`): only the types listed, the rows of an image below a line which is an image, the APC sent to `image_tty`, `intact=image`, `image_align` (the middle of the fold width or of the terminal width by default, `left`, an unknown value dies), `image_width` (a large image takes up to 90% of the fold or terminal width by default, centered in the whole; centered over the run-in width at the right of the fold width as well with `image_room`, which mdee gives when it derives the fold width, as for `table_width`; `100%`, a number of columns; a small image keeps its size; an unknown value dies), what is not shown, `image_missing` (a path not found in red, with images shown or not; not a URL, a code span or the standard input), GitHub URLs of the repository, `--refill` below an image; `image_source=0` (the rows in place of the line of the image, Markdown or HTML; a missing file and an inline image as they are; `intact=image`; `--refill` below it); the terminal is given by `image_term`; the `width`/`height` of an HTML `<img>` as its size in points (`size` of Text::ANSI::Image 0.05, skipped with an older one: a pixel of the image is a point, so `width="128"` of a 64-pixel image takes twice the cells; a percentage and `data-width` are not taken)
- `t/20_mermaid.t` - `image_types=mermaid` with a stub of `mmdr` that fails on options it does not have: the rows below the closing fence, two runs for each diagram (the size and the image), the background in the file of `-c`, the cache (private to the user), the dark theme and the look by the config, scale 1, a size not told, the own `-c` and `-w` of the command, a quoted command, a diagram that fails (tried again; its message below the fence, in a box as wide as the terminal with the name of the command, joined by GS with `intact=image`, without the escape sequences of the command; `not found` in the box for a `mermaid_command` not installed, nothing for the default one not installed or a command that fails without a word; `--refill` below a message), a block in an HTML comment (not drawn), the class `.mermaid` of pandoc (not `.mermaidx`, nor `.mermaid` in a quoted value), `intact=image` (the rows on the line after the fence), `--refill` above and below a diagram, an unwritable cache, a symbolic link in place of the cache (not used), files cleaned up by the system (drawn again); the cache is in `TMPDIR`; the tests give `mermaid_scale=3` and `image_align=left`, and check the default scale 1.5 apart; `diagram_source=0` (the code block of a diagram drawn replaced by the note of `source` and nothing else changed: the type `mermaid` on the top of an empty box when the code says nothing more, `accTitle` and the lines of an `accDescr { ... }` block, the `caption` of the attributes of pandoc, the type and not the attributes on the top, the code of perl and of a diagram not drawn kept, `note.source=none` without a box and nothing above the rows when there is nothing to say, no note when the source is shown, `intact=image` joining the lines of the note into one and the rows into another, `--refill` above and below)
- `t/21_box.t` - `box_lines`: fit to the text with a space before the right border, the label, `fill`, a long line folded (at spaces), `margin`
- `t/22_mermaid_mmdc.t` - `image_types=mermaid` with a stub of `mmdc`: a run for each diagram from a .mmd file, the look by the options of mmdc and `-p`, no option of mmdr, the dark theme, the proxy not given with `-p` of the command, the config of Mermaid in `-c` and not with `-c` of the command, the command found in `PATH`, the stack of JavaScript left out of the message, the browser found (`browser`; the newest executable headless shell of the cache first, also from `~/.cache/puppeteer`), all in one run of a Markdown file and one by one when one has an error, a single diagram from a .mmd file, the directory of the run (under the cache, the home directory kept, only `{}` in `.puppeteerrc.json`); the cache is in `TMPDIR`
- `t/23_mermaid_mermaidx.t` - `mermaid_command` named `mermaidx` with a stub: a run for each diagram with `-q -t -b --scale`, no option of mmdc or mmdr, the message of a failure without the Python traceback
- `t/24_definition.t` - the colon of a definition in `definition_mark` (`L20` / `L10`, as `code_mark`; its own default, not a fallback to `emphasis_mark`, which the default theme `nomark` hides), each definition of a term and one after a paragraph of the one before, a definition by `~` indented by two spaces (folded after the mark, and kept on its own line by refill), not the caption of a pipe or simple table, not in a code block or inside a line; a long definition folded with the continuation lines indented after the colored colon; `--show definition_mark=0`, `--cm definition_mark`
- `t/26_omit.t` - `omit=comment:front_matter`: the HTML comments that are lines of their own left out (not one with text after it on its line, nor one in a code block), with the empty line after one that is after an empty line (also at the top, and in a CRLF file), and the front matter with the empty lines after it; each alone; `--refill` below the comments left out; an unknown part is an error
- `t/28_rcfile.t` - the startup file (`~/.config/mdee/mdeerc`, `~/.mdeerc`) by `getoptex` in a tempdir HOME, seen in the `--pane` of nup by the dry-run: `option default`, an option of its own before and after the file, the command line over `option default`, `GETOPTEX_NO_USER_SETTINGS=mdee`; skipped without `getoptex`. t/01 sets `GETOPTEX_NO_USER_SETTINGS=mdee` and t/27 a tempdir HOME, not to read the file of the user
- `t/10_blocks.t` - `App::Greple::md::Blocks`: both parsers report the same paragraph lines (skipped without one); fenced containers (`cut_at_fences`: `::: note`, `:::note info`, `:::message alert`, found by the module, not by the parsers, which take the fences as lines of a paragraph; `fence_lines` finds them as md.pm finds a fenced code block: an opening fence indented by up to three spaces with something after the colons, the first closing fence below of colons only and at least as long; code blocks are blanked first; a container inside another is not looked for, nor the markers of a quote; an opening fence never closed is text, and one without its own closing fence takes the next one; these are in LIMITATIONS of Blocks.pm), CRLF, not in a code block
- `t/Util.pm` - Test helper for greple-based tests
- `t/runner/` - Submodule (p5-script-runner) for finding greple path
- `t/test.md` - Test Markdown file

**Important:** Documentation (POD) must be written in `script/mdee`. At release time, `minil release` hooks append the POD from `script/mdee` to `lib/App/mdee.pm` (see `minil.toml`).

## Development

`./script/mdee` automatically adds `../lib` to `PERL5LIB` when `../lib/App/Greple` exists, so the local `lib/App/Greple/md.pm` is used during development without needing `cpanm .`.

### Testing Colors

```bash
./script/mdee t/test.md              # light mode (nup style)
./script/mdee --mode=dark t/test.md  # dark mode
./script/mdee -p t/test.md           # pager style
./script/mdee -f t/test.md           # filter style (stdout)
./script/mdee --list-themes          # show theme samples
```

### Theme System

Built-in themes are defined as Bash associative arrays:
- `theme_light` - Light mode theme (full definition, includes `[base]`)
- `theme_dark` - Dark mode theme (differences from light, includes `[base]`)

Dark theme inherits undefined keys from light immediately after declaration (before config.sh is sourced). This ensures that both arrays have all keys, so config.sh and theme files can safely use `+=` on any key.

#### Theme as Transformation

Themes are not independent definitions — they are **transformations applied to `theme_light`/`theme_dark` and optionally `md_config[]`**. Each theme file is a Bash script that modifies these arrays directly:

```bash
# share/theme/warm.sh — change base color
theme_light[base]='<Coral>=y25'
theme_dark[base]='<Coral>=y80'
```

```bash
# share/theme/hashed.sh — enable closing hashes on h3-h6 via md module config
md_config+=(hashed.h3=1 hashed.h4=1 hashed.h5=1 hashed.h6=1)
```

#### Chaining Themes

The `--theme` option is an array with a callback (`@!` type). The default is `(hashed nomark markcell doubleline)`, declared as a Bash array before `OPTS` (the OPTS default is empty; getoptlong.sh preserves pre-declared arrays). Themes support comma-separated values and repeated options. Themes accumulate (added to the default); use `--no-theme` to clear. Duplicate themes are removed by `uniq_array`. Themes are applied in order, each modifying `theme_light`/`theme_dark`:

```bash
mdee file.md                        # default: hashed + nomark + markcell + doubleline
mdee --theme=warm file.md           # the default themes + warm
mdee --no-theme file.md             # no theme (show all markup)
mdee --no-theme --theme=warm        # warm only (clear default first)
```

Processing flow:
1. Each theme file is sourced in order (modifies `theme_light`/`theme_dark` and/or `md_config[]`)
2. `load_theme "$mode"` copies the final result to `colors[]`
3. `expand_theme` expands `${base}` references

#### Theme File Locations

Search order for theme files:

1. User theme: `${XDG_CONFIG_HOME:-$HOME/.config}/mdee/theme/NAME.sh`
2. Share theme: `$share_dir/theme/NAME.sh` (installed via distribution or `../share` in development)

The `find_share_dir()` function discovers the installed share directory via `@INC`, with a development fallback to `$0/../share`.

#### User Configuration as Theme

Config.sh and theme files can also modify colors and md module config:

```bash
# config.sh or theme file: change base color
theme_light[base]='<DarkCyan>=y25'
theme_dark[base]='<DarkCyan>=y80'

# config.sh or theme file: enable hashed headings via md module config
md_config+=(hashed.h3=1 hashed.h4=1 hashed.h5=1 hashed.h6=1)
```

#### Theme Listing

- `--list-themes`: Shows preview samples for all available themes. Field names are theme keys excluding `base`.
- Color specs use [Term::ANSIColor::Concise](https://metacpan.org/pod/Term::ANSIColor::Concise): `L00`-`L25` (gray scale), `${base}` (placeholder), `+l10`/`-l10` (lightness adjust), `D`/`I`/`U`/`E` (bold/italic/underline/erase), `FG/BG`.

### User Configuration

Config file: `${XDG_CONFIG_HOME:-~/.config}/mdee/config.sh`

Startup file: `~/.config/mdee/mdeerc` (or `~/.config/mdeerc`, `~/.mdeerc`), the rc file of Getopt::EX, expanded by `getoptex expand mdee -- "$@"` before `getoptlong.sh` parses the options (nothing without `getoptex`). It is for options of the user's own; defaults belong to config.sh. It is expanded before `GETOPTEX_NO_USER_SETTINGS` gets `nup`, so the file of mdee is read and that of nup is not.

The config file is sourced at global scope (not inside a function), so `declare -A` creates global variables. This allows custom themes to be defined in config.sh.

The `default` associative array supports:

| Key | Option | Example |
|-----|--------|---------|
| `default[mode]` | `--mode` | `dark` |
| `default[theme]` | `--theme` | `custom` |
| `default[style]` | `--style` | `pager` |
| `default[width]` | `--width` | `170` |
| `default[fold_width]` | `--fold-width` | `80` |
| `default[base_color]` | `--base-color` | `DarkCyan` |
| `default[lateral]` | `--lateral` | `1` |
| `default[keep]` | `--keep` | `table=all` |

`--lateral` and `default[lateral]` are both left out with `-o`, which writes the pages as without it (as nup does); `default[lateral]` is also left out where nup cannot make the row (`-w`, rows, PDF; with `--parallel`, App::nup 1.17 puts the files side by side in one row), while `-L` given with `-w` is an error; with `--lateral` set either way, `default[width]` is not used, because `-w` after the file name would make rows of the pages again.

Priority: command-line option > config default > built-in default.

`md_config`/`pass_md` entries added by config.sh are set aside while it is sourced and appended again after the theme files, so a user setting such as `md_config+=(table_cell_mark=∙)` overrides the default themes (`markcell`, `nomark`). Order of application: themes → config.sh entries → `--config`.

Config defaults for `default[theme]` are applied only when `--theme`/`--no-theme` is not specified on the command line. A `theme()` callback sets `_theme_specified` flag to track this.

The `--base-color` option default is empty (no override). Base color is determined by:
1. `--base-color` option (highest priority)
2. `default[base_color]` in config.sh
3. Theme's `[base]` key (e.g., `<RoyalBlue>=y25` for light)

### The `--config` Option

The `--config` option sets config parameters via `Getopt::EX::Config`. It uses `%!` (hash with callback) to preserve spaces in values, accumulating entries in `_config[]`.

Routing logic:
- Keys existing in `theme_light` (`base`, `FILE`, `FILE_FORMAT`) → consumed by bash, applied to both theme arrays
- Everything else → appended to `md_config[]`, forwarded to md module as config params

```bash
for _entry in "${_config[@]}"; do
    _key=${_entry%%=*} _val=${_entry#*=}
    if [[ -v theme_light[$_key] ]]; then
        theme_light[$_key]="$_val"
        theme_dark[$_key]="$_val"
    else
        md_config+=("$_entry")
    fi
done
```

Color labels (h1, bold, etc.) go to md_config and are handled by the md module's `Getopt::EX::Config` (pre-declared with `undef` default). Priority: default colors → config params → `--cm`.

Note: `--cm` is passed to the md module (before `--` in greple invocation), so it only works for md module labels (lowercase: `h1`, `bold`, etc.). Theme keys `FILE`/`FILE_FORMAT` are passed to greple's own `--cm` (after `--`), so they can only be set via `--config`, not `--cm`.

## Implementation Notes

### Pipeline Architecture

mdee constructs a pipeline dynamically:

```mermaid
flowchart LR
    A[Input File] --> B[greple -Mmd]
    B --> G{style?}
    G -->|nup| H[nup]
    G -->|pager| J[pager]
    G -->|cat/filter/raw| I[stdout]
    H --> I
    J --> I

    subgraph "Syntax Highlighting + Table Formatting + Text Folding"
        B
    end
    subgraph "Output"
        H
        J
    end
```

Each stage is controlled by `--style` and individual `--[no-]fold`, `--[no-]table`, `--[no-]trim`, `--[no-]rule`, `--[no-]nup` options. Fold and table processing are handled within the greple `-Mmd` module (not as separate pipeline stages).

`--parallel` (`-V`) shows two or more files side by side: greple already separates files with `\f`, so `run_nup` invokes `nup -V --pane=$_cols - --pages` and ansicolumn lays the pages out as panes (one per file; without `--pane`, `_cols` is the smaller of the file count and the panes that fit, `_total / pane_width`, as nup counts them, so the fold width follows). The files beyond the screen go on below, or to the right with `--lateral`, instead of narrowing the panes. Until 1.18 `_cols` was the file count, chosen for two files side by side without thinking of more. With a single file the option is ignored.

`--[no-]filename` controls the file name label that greple prints at the top of each file (`--filestyle=once`, format and color from the `FILE_FORMAT`/`FILE` theme keys): `--no-filename` passes `-h` to greple so that panes start with the text. The label is only printed for more than one file anyway.

`--width` (`-w`) is the output width, as in ansicolumn: when given, it replaces `COLUMNS` in the pane-count and fold-width calculation (`_total`), and `run_nup`/`run_column` pass `--pane=$_cols` plus `-w N` after the file name `-` so nup agrees with mdee on the pane count. `--fold-width` sets the fold/table width directly (`fold_width`); its default is `_total / _cols - 3 - runin` with nup, or the output width without nup. With nup (and fold and table on, and no `--cat-v`) tables are kept intact (`_intact`): the md module gets `intact=table` and joins the lines of every formatted table into one by US (0x1F, `$INTACT_SEP`), the last newline kept, and `run_nup`/`run_column` give `--intact` to ansicolumn after the file name `-` (`intact_opts`, kept apart from `column_opts`, which would fix the pane count). ansicolumn lays those lines out without folding them when they fit the pane, so the table width (`table_width`) is then `fold_width + runin - 1` when the fold width is derived: the run-in room is free for tables, but one column, so that a rule does not touch the pane border. A fold width given by the user is the table width as it is. Both have `default[...]` config keys. The 3 is for borders and padding; the run-in width is kept free by ansicolumn when it folds the panes. `--runin`/`--runout` (default 4, the ansifold default, so that Japanese text is folded well) and `--runlen` (`:!=i`, a callback that sets both, so the later option wins) are always given to nup in `pass_nup` (App::nup >= 1.09), which passes them to ansicolumn after `~/.ansicolumnrc`; otherwise a larger run-in in the rc file would make the outer fold break lines, such as table rules, that fill the fold width. `--boundary` (default `word`; `space` or `none`) is given to nup in `pass_nup` the same way (App::nup >= 1.10), because ansicolumn's `--document` only sets the boundary when it is not set and a `--boundary=none` in `~/.ansicolumnrc` would otherwise break paragraphs inside words; it is also given to the md module as `fold_boundary`, so that the lines that the md module folds break at the same places. nup 1.10 counts only the arguments before the first option as files, so the `-w N` given after the file name `-` does not switch off page mode.

### Style System

The `--style` (`-s`) option controls which pipeline stages are active:

| Style | fold | table | rule | nup | pager | Use case |
|-------|------|-------|------|-----|-------|----------|
| `nup` (default) | on | on | on | on | - | Multi-column paged output |
| `pager` | on | on | on | - | on | Single-column with pager |
| `cat` | on | on | on | - | - | Output to stdout |
| `filter` | - | on | on | - | - | Piping / stdin |
| `raw` | - | - | - | - | - | Highlight only |

Shortcuts: `-f` = `--style=filter`, `-p` = `--style=pager`

```bash
mdee -s pager file.md       # fold + table, output to pager
mdee -f file.md             # table only (filter mode)
mdee -p file.md             # fold + table + pager
mdee -f --fold file.md      # filter + fold override
```

#### Implementation

Style defaults are applied after option parsing using a sentinel value:

```bash
[        style | s  :       # output style      ]=nup
[       filter | f   !      # filter mode       ]=
[        plain | p   !      # plain mode        ]=
[         fold |            # line folding      ]=_
[        table |            # table formatting  ]=_
[         trim |            # trim table cell spaces]=1
[          nup |            # use nup           ]=_
[         rule |            # table rule lines  ]=_
```

- `fold`/`table`/`nup`/`rule` default to sentinel `_` (not user-set)
- `trim` defaults to `1` (always on unless explicitly `--no-trim`), not style-dependent
- After getoptlong.sh, style defaults are applied only to sentinel values
- Explicit `--fold`/`--no-fold` sets the value to `1`/empty, overriding style
- `filter()` and `plain()` callbacks set `$style` during option parsing
- The `!` marker triggers the callback when option is parsed

```bash
filter() { style=filter; }
plain()  { [[ $plain ]] && style=pager || style=nup; }

# After getoptlong.sh:
case $style in
    nup)    style_defaults=([fold]=1 [table]=1 [nup]=1 [rule]=1) ;;
    pager)  style_defaults=([fold]=1 [table]=1 [nup]=  [rule]=1) ;;
    ...
esac
[[ $fold  == _ ]] && fold=${style_defaults[fold]}
[[ $table == _ ]] && table=${style_defaults[table]}
[[ $nup   == _ ]] && nup=${style_defaults[nup]}
[[ $rule  == _ ]] && rule=${style_defaults[rule]}
[[ ${rule:-} ]] && rule='│'
```

#### Pager Stage

When `style=pager`, the `run_pager` function is appended to the pipeline:

```bash
run_pager() { invoke ${PAGER:-less}; }

# Set defaults for less environment
export LESS="${LESS:--R}"
export LESSANSIENDCHARS="${LESSANSIENDCHARS:-mK}"

# Added to stages when style=pager:
[[ $style == pager ]] && stages+=(run_pager)
```

- `LESS=-R`: Required for ANSI color sequences (set when `LESS` is not defined)
- `LESSANSIENDCHARS=mK`: Recognize SGR (`m`) and erase line (`K`) sequences (set when not defined)
- These affect both direct pager mode and `nup` (which invokes `less` internally)
- User's existing environment settings are not overridden

#### Command Invocation Wrapper

All `run_XXX` functions use `invoke` to execute commands. When `debug > 1` (`-dd`), it prints the full command to stderr. In dryrun mode, `invoke` prints the command line to stdout instead of running it, and the dryrun block captures each stage's line and joins them with ` \` + newline + `    | `, so that `mdee -n` shows a pipeline that can be pasted into a shell. `quote_args` leaves an argument as it is when it consists of safe characters (`[-A-Za-z0-9_./:=,+%@]`) and wraps it in `'...'` otherwise (more readable than `printf %q`):

```bash
invoke() {
    (( debug > 1 )) && echo "debug: $(quote_args "$@")" >&2
    [[ ${dryrun:-} ]] && { quote_args "$@"; return; }
    "$@"
}
```

Debug levels:
- `-d` (`debug > 0`): `theme_light[]`/`theme_dark[]` values (sourceable format), pipeline stage names
- `-dd` (`debug > 1`): above + full command lines for each pipeline stage

Dryrun combinations:
- `-n`: print the command lines of the pipeline (stdout), without executing
- `-dn`: also the stage names (`debug: stages: run_greple run_nup`, stderr)
- `-ddn`: also each command line as `debug: ...` on stderr (the tests match these lines)

`-n` does not show the environment mdee sets (`LESS`, `LESSANSIENDCHARS`, and `PERL5LIB` when `./script/mdee` runs from the repository).

A stage in `stages[]` is either a `run_*` function, which calls `invoke` itself, or a command line written as shell words (`"sed -e 's/a/b/'"`).  Each stage is turned into a call in `calls[]`: a function is called as it is, and a command line becomes `invoke COMMAND LINE`, so it also stops in dryrun mode and shows up in `-dd`.  The real run `eval`s the calls joined with `|`; dryrun `eval`s them one by one in `$(...)` and joins their output, so both use the same calls.

In dryrun mode the stage functions really run, in a `$(...)` subshell each, up to their `invoke`, so what `-n` prints is the command the function builds, with all its branches.  A stage function must therefore not set variables that a later stage relies on: in dryrun mode the assignment stays in the subshell, and `-n` would show a pipeline different from the real one.  Prepare such values before the stages run, as `column_opts` is.

### App::Greple::md Module

Syntax highlighting, table formatting, and text folding are handled by the `App::Greple::md` Perl module. mdee invokes `greple -Mmd::config(mode,fold,fold_width,table,table_trim,rule,heading_markup,...) -- --filter --filestyle=once --color=always ... -- FILES`.

- `-Mmd::config(...)`: Module config params (mode, fold, fold_width, table, table_trim, rule, heading_markup, hashed.*, color labels)
- `--show LABEL=VALUE`: Field visibility control; passed from `show[]` array
- `pass_md[]`: Passthrough options for md module (e.g., `--colormap` via `:>pass_md`)
- Options before `--` are module-specific; after `--` are greple options
- A second `--` ends the greple options before the file names, so that a file name starting with `-` (given to mdee after `--`) is a file, not an option of greple
- Fold controlled via `fold=1`; md module adds `--fold-by $fold_width $fold_runin $fold_runout $fold_boundary` to its default option

### Protection Mechanism (protect/restore)

Early-processed regions (code blocks, inline code, comments, links) are replaced with ANSI-based placeholders `\e[256mN\e[m` to protect them from later patterns.

- Placeholder uses SGR 256 (impossible color, terminals ignore) + index into `@protected` array
- The `\e[m` reset at end enables **cumulative coloring**: when `apply_color` wraps placeholder with outer color (e.g., heading), it re-inserts the outer color after the reset
- Each step is a `Step` object: `Step(sub{})` (always active) or `Step(label => sub{})` (controllable via `--show`)
- Pipeline order determined by `build_pipeline()` based on `heading_markup`

#### Pipeline Architecture

Steps are organized into three groups:

```perl
my @protect_steps = qw(front_matter code_blocks comments image_blocks image_links images links);
my @inline_steps  = qw(inline_code horizontal_rules bold_italic bold italic strike);
my @final_steps   = qw(definitions blockquotes);
```

The `headings` step always calls `restore()` → color → `protect()`,
enabling cumulative coloring regardless of position. Its position
in the pipeline is controlled by `heading_markup`:

**`build_pipeline()` logic:**
- `heading_markup=0` (default): `@protect_steps`, **headings**, `@inline_steps`, `@final_steps`
- `heading_markup=1` or `all`: `@protect_steps`, `@inline_steps`, **headings**, `@final_steps`
- `heading_markup=bold:italic`: `@protect_steps`, bold, italic, **headings**, inline_code, horizontal_rules, strike, `@final_steps`

When `heading_markup` is a colon-separated step list, specified steps
are moved before headings while remaining inline steps stay after.
This allows selective markup inside headings (e.g., bold but not code).

Links are always processed before headings (in `@protect_steps`), so
OSC 8 hyperlinks in headings remain clickable regardless of
`heading_markup`.

The `colorize()` loop calls `$step->active` and `$step->run`:

```perl
for my $name (build_pipeline()) {
    my $step = $colorize{$name};
    $step->run if $step->active;
}
```

### Code & Emphasis Color Labels

Code-related and emphasis-related theme keys map directly to module labels:

| Theme Key | Module Label | Description |
|-----------|-------------|-------------|
| `code_mark` | `code_mark` | Fenced code block delimiters (```` ``` ````, `~~~`) |
| `code_tick` | `code_tick` | Inline code backticks (`` ` ``) |
| `code_info` | `code_info` | Fenced code block info string |
| `code_block` | `code_block` | Fenced code block body (with `;E`) |
| `code_inline` | `code_inline` | Inline code body (without `;E`) |
| `emphasis_mark` | `emphasis_mark` | Emphasis markers (`**`, `*`, `__`, `_`, `~~`) |
| - | `meta_mark` | Front matter delimiter lines (`L15/L10E` / `L10/L15E`) |
| - | `meta_block` | Front matter body (`L25/L12E` / `L00/L13E`) |

`emphasis_mark` is the default color for all emphasis markers. Per-type overrides
(`bold_mark`, `italic_mark`, `strike_mark`) can be defined via `--cm` and take
priority when present. This follows the same pattern as `code_tick` / `code_inline`.

```bash
# Light mode
[code_mark]='L20'
[code_tick]='L15/L23'
[code_info]='${base_name}=y70'
[code_block]='/L24;E'
[code_inline]='L00/L23'
[emphasis_mark]='L18'

# Dark mode
[code_mark]='L10'
[code_tick]='L15/L05'
[code_info]='L10'
[code_block]='/L05;E'
[code_inline]='L25/L05'
[emphasis_mark]='L10'
```

The `code_block` label includes `;E` (erase line) for full-width background on fenced code blocks. `code_tick` has background color matching `code_inline` for visual continuity, with dimmer foreground. `code_inline` has explicit foreground (`L00`/`L25`) to prevent heading foreground from bleeding through in cumulative coloring.

Inline code backticks are displayed as `` `content´ `` using `code_tick` color for the markers. Multi-backtick delimiters (``` `` ```, ```` ``` ````, etc.) are collapsed to a single pair, with optional surrounding spaces stripped per CommonMark. The open/close markers are configurable via `tick_open`/`tick_close` config parameters (default: `` ` `` / `´`).

Regex patterns used by the md module:

Fenced code blocks ([CommonMark](https://spec.commonmark.org/0.31.2/#fenced-code-blocks)):
```
^ {0,3}(?<bt>(?<fc>[`~])\g{fc}{2,}+)(.*)\n((?s:.*?))^ {0,3}\g{bt}\g{fc}*+\h*$
```

The closing fence is the same character as the opening one and at least as long, followed only by spaces or tabs; it is shown as written.  The `code_blocks` step uses the same rule with numbered captures.  A fence that is never closed is not treated as code (CommonMark would run it to the end of the document).

ATX headings ([CommonMark](https://spec.commonmark.org/0.31.2/#atx-headings)), for each level `$hdr` from `######` down to `#`: `^( {0,3}$hdr(?:\h+.*)?)$`.  Up to 3 spaces of indentation are allowed, and a line of `#`s alone is an empty heading; `#foo` (no space) and seven `#`s are not headings.

Inline code ([CommonMark Code Spans](https://spec.commonmark.org/0.31.2/#code-spans)) uses the `$CODE` pattern, which matches both single and multi-backtick spans. For multi-backtick (2+), optional leading/trailing spaces are stripped per CommonMark spec.

### Front Matter

Front matter at the top of the file (`front_matter()`: TOML between `+++` lines, YAML from `---` to `---` or `...`, not with a blank line right after the opening `---`, as pandoc defines it) is shown as a fenced code block: the first step, `front_matter`, colors the body with `meta_block` and the delimiter lines with `meta_mark` alone, as a fenced code block does, so that each can have its own background; by default the delimiter lines have the background of the file name label (`FILE`) and the body one a little apart, so that the front matter is striped; set to empty, `meta_block` falls back to `code_block` (`fallback_color()`, as `bold_mark` falls back to `emphasis_mark`), and without `meta_mark` (`defined_color()`) a delimiter line is `code_mark` inside the `meta_block` color, so that the background runs over the whole block, unlike a fenced code block; they are named `meta_*` because `front_matter` is the config switch and color labels share the config namespace, and protects the whole, so that no other markup applies (a `---` would otherwise be a rule, a `# comment` a heading). It is excluded from folding by `--exclude &__PACKAGE__::front_matter_region`, which finds the region by the line count `$front_lines` that `begin()` sets, because the text is colored by then, and refill leaves it alone. Front matter is not in CommonMark or GFM (checked 2026-11-09); config `front_matter=0` takes the lines as Markdown.

### Control Characters in the File

`begin()` first calls `remove_controls`, so that a Markdown file from someone else cannot send anything but colors to the terminal: OSC (title, clipboard, hyperlink), DCS, CSI other than SGR, other escape sequences, C0 controls except `\t \n \f \r`, DEL and C1. OSC and CSI use `$osc_re` and `$csi_re` of Text::ANSI::Fold, which also take the 8-bit forms; `$STRING` has the same form for DCS, SOS, PM and APC. ECMA-48 ends these with ST only; BEL is taken too, as in `$osc_re`, because terminals use it. A string sequence without a terminator, or with a control character that a command string cannot have, loses only its introducer, and its text stays. SGR stays, because a colored file is a reasonable input, except `\e[256m`, the mark of `protect()`: `\e[256mN\e[m` in a file would bring back protected text or die in `restore()`. The file name label is printed by greple and is not covered. A theme name is looked up only in the theme directories, and `load_theme_file` rejects one with `/`, so that `--theme=../../foo` does not leave them. Only a name with `/` is taken as a file (`--theme=./my.sh`), so that a file in the current directory with the name of a theme (the default `hashed`) is not run.

### The `--begin` Option of the md Module

`--begin FUNCTION` before `--` is an option of the md module (`deal_with`, `@opt_begin`), like `--cm`: `begin()` calls each function first, with the text in `$_`, before `refill`, `colorize` and `format_table`. The `--begin` of greple after `--` is too late, because the module's own `--begin` from its default option comes first and `-M` must be at the beginning of the arguments. Functions are parsed once with `parse_func` of Getopt::EX::Func (a public API), `PACKAGE => 'main'` as in greple; a `sub{...}` is allowed. `resolve_function` finds the function and requires its package when it is not defined yet (a function defined by a module given with `-M` is used as it is), so a function in a module of its own needs no `-M`, which would have to come ahead of `-Mmd`. A name without a package is looked for in `main`, as in greple, and then as `App::Greple::md::name::name`. A function or a package that is not found is only warned about and skipped, while a module that exists and does not compile still dies. An extension that needs Perl code is therefore `lib/App/Greple/md/name.pm` with a function `name` and a theme with one line, `--begin '&name'`, not a part of `md.pm`. Perl's `AUTOLOAD` was tried for this and not used: it hides the check that the function exists, and a mistyped call inside `md.pm` would end up in it. In config.sh or a theme: `pass_md+=(--begin 'sub{ ... }')`.

### The `widen` Function (experimental)

`App::Greple::md::widen::widen` is a function for `--begin` (`-t widen`; `chars=2460-24FF:3248-324F` as a parameter). The theme lists the characters in the array `widen_chars` (with `+=`, one entry per line with a comment) and passes them as `chars`, so that config.sh, which is sourced before the themes, can add more with `widen_chars+=(...)`; the list depends on the terminal and its font, not on the code. The default of `chars` in the module (`2460-24FF:1F5D1`) is for greple without mdee. Circled digits (U+2460-U+24FF) have East Asian Width Ambiguous: one column to the tools and to the terminal, while macOS terminals (iTerm2 and Terminal) draw them over two, on top of the next character. The default `chars` is `2460-24FF:1F5D1`: the wastebasket 🗑 (U+1F5D1) has East Asian Width N and no Emoji_Presentation, so it is one column too, and is drawn as a two-column emoji. Menlo has no such glyphs, so a font fallback is the likely reason. Setting the terminal to treat Ambiguous as wide is no answer, because the box-drawing characters of the tables are Ambiguous too. The function adds U+00A0 after each character (after a variation selector U+FE0E or U+FE0F that follows it, possessively, so that the space does not cut the selector off the character), so that every tool counts two columns: a no-break space because `trim` of ansifold removes only ASCII spaces, so the column stays at the end of a folded line; at the end of a table cell it is kept, as the cell separator pattern of `format_table` trims other spaces but not U+00A0: a cell has no space at its right since the table styles lost it, and the character would touch the separator. Fenced code with an info string, code spans, link destinations and autolinks are passed over by `(*SKIP)(*FAIL)`; fenced code without one is changed, because it is often a figure or an output (the README of OMC has such a figure), while a program must stay as written. It runs before `refill`, as all functions of `--begin` do.

### Text Folding (md module)

Text folding is handled within the `App::Greple::md` module using `-Mtee` to pipe matched regions through `ansifold`. The md module defines `--fold-by` as a greple option in its `__DATA__` section, and `--fold` is dynamically defined in `finalize()` via `$mod->setopt()` as a command option alias. The module option `--fold` enables folding via config.

#### Fold Architecture

- `fold` config parameter (default: 0) enables/disables folding
- `fold_width` config parameter (default: 80) controls the fold width
- `fold_boundary` config parameter (default: `word`; `space` or `none`, checked in `finalize()`) is given to ansifold as `--boundary` after `--smart`, which sets `word`; mdee passes its `--boundary` here as well as to nup, so that the paragraphs folded by the md module (lists, quotes, refill) and those folded by nup break at the same places (before 2026-11-30 it went only to nup, and with refill on, `--boundary=space` had no effect on most paragraphs)
- `fold_runin`/`fold_runout` config parameters (default: 4, the ansifold default) are the run-in and run-out widths for the line breaking of folded lines; mdee passes its own `--runin`/`--runout` values (default 4 as well), so the folded lines run in by exactly the width that mdee keeps free in the pane and the outer fold (nup) never breaks them again
- `finalize()` defines `--fold` as `--fold-by $fold_width $fold_runin $fold_runout $fold_boundary` via `$mod->setopt()` (for direct command-line use); `--fold-by` takes the four values as `$<shift>` arguments
- When `fold=1` in config, `finalize()` adds the same `--fold-by ...` to the module's default option
- mdee passes `fold=1,fold_width=$width` in config when fold is enabled
- The `--fold-by` option in `__DATA__` uses `-Mtee "&ansifold"` with `--exclude` patterns for code blocks, HTML comments, and tables. The lines it folds are `{LIST_ITEM}`, `{DEFINITION}`, `{QUOTE_LINE}` (a line starting with up to three spaces and one or more `>` markers, with the SGR sequences the `blockquotes` step puts around them) and, with `refill`, the joined paragraphs
- Formatted tables are excluded from folding by `--exclude &__PACKAGE__::table_regions`: `table_regions()` builds its pattern from the config at run time and matches three or more consecutive lines that start with a border/rule character, a dash, whitespace, or the first character of a configured mark (`table_wrap_mark`, `table_cell_mark`) and contain a column separator, where the block must include a separator row such as `───┼───`, so that list items containing `|` are not mistaken for a table. It works in trim and non-trim, rule and non-rule modes, including wrapped continuation lines. A `define` in `__DATA__` cannot depend on the config because option text is expanded when the module is parsed, before `finalize()` runs. Non-ASCII characters in `__DATA__` patterns must be written as `\x{2502}`-style escapes: the pattern text is not decoded, so literal box-drawing characters never match decoded input

#### Definition List Pattern

`(?:\A|\G\n|\n\n).+\n\n?( {0,2}{SGR}[:~]{SGR_END}\h+.*\n)`

The `definitions` step, the first of `@final_steps`, colors the mark of each definition of a definition list with `definition_mark` (`:` or `~`, indented by up to two spaces, as pandoc defines it): a term of one line after a blank line (or at the start), its first definition on the next line or after a blank line, and the lines going on from there (next to it, indented, or a `: ` after blank lines) make the list, and the mark at the start of a line in it is colored; a caption of a table (`: caption`) is not taken, because the line above it is a row of the table, not a blank line (pandoc writes the same shape for both, so the line above the term tells them apart), and a definition in a quote is not, as `{DEFINITION}` does not fold it either, so the colon is in SGR sequences when the text is folded; `{DEFINITION}` and `{AUTOINDENT}` take `{SGR}[:~]{SGR_END}`, as `{QUOTE_LINE}` takes the sequences around `>`. The sequences belong to the part of `{AUTOINDENT}` that becomes spaces, not to the named group, so nothing of the color is repeated on the continuation lines.

- `(?:\A|\G\n|\n\n)`: Start of file, or after previous match, or after blank line
- `.+\n`: Term line
- `\n?`: Optional blank line between term and definition
- `( {0,2}{SGR}[:~]{SGR_END}\h+.*\n)`: Capture group for definition line (only this part is processed); the colon is colored by then

#### Table Formatting in md Module

Table formatting is handled within the `App::Greple::md` module's `begin()` function, which orchestrates `colorize()` (syntax highlighting) followed by `format_table()`:

```perl
sub begin {
    colorize()    if $config->{colorize};
    format_table() if $config->{table};
}
```

Stage execution is controlled by config flags: `colorize` (default: 1), `table` (default: 1). Fold is not controlled in `begin()` because it operates via greple's pattern matching pipeline (`-Mtee`), not text transformation in the `begin` hook.

`format_table()` detects table blocks via `(^ {0,3}\|.+\|\h*\n){3,}` (spaces after the last pipe are allowed, as in GFM, and removed from the block before formatting; a row with a trailing space used to split the table in two and stay as written) and processes each block:

```perl
s{(^ {0,3}\|.+\|\n){3,}}{
    my $block = $&;
    my($right, $center) = parse_separator(\$block);
    my @sep_opt;
    if ($config->{table_trim}) {
        @sep_opt = ('-rs', '\s*\|\s*', '--item-format= %s ', '--table-remove=1,-0', '--padding');
    } else {
        $_++ for @$right, @$center;
        @sep_opt = ('-s', '|');
    }
    my @align = (
        @$right  ? ('--table-right='  . join(',', @$right))  : (),
        @$center ? ('--table-center=' . join(',', @$center)) : (),
    );
    my @fit;   # -w table_width and/or --cell table_cell (see below)
    my $formatted = call_ansicolumn($block, @sep_opt, '-o', $sep, '-t', '--cu=1', @align, @fit);
    fix_separator($formatted, $sep);
}mge;
```

**Escaped pipes**: the split regex excludes a `|` preceded by a backslash (`(?<!\\)\|`, also in non-trim mode, which therefore uses `-rs` too), so `\|` stays inside its cell. It is displayed as written; backslash escapes in general (`\*`, `` \` ``, `\|` → `|`) are not processed by the md module yet.

**Trim mode** (`table_trim=1`, default): Strips cell whitespace with `-rs '\s*\|\s*'`, adds padding with `--item-format=' %s '`, removes the leading/trailing empty columns created by `|` delimiters with `--table-remove=1,-0`, and uses `--padding` to pad the last column to full width.

**Non-trim mode** (`table_trim=0`): Uses `-s '|'` as simple separator. Column numbers from `parse_separator` need `+1` offset because the leading `|` creates an empty column 1 in ansicolumn's split.

1. **Alignment parsing** — `parse_separator()` analyzes the separator line and returns raw column number arrays:

```perl
sub parse_separator {
    my $blockref = shift;
    my $SEP = qr/^\h*+\|(\h*+:?+-++:?+\h*+\|)++\h*+$/mn;
    my ($sep_line) = $$blockref =~ /($SEP)/;
    return ([], []) unless defined $sep_line;
    my @cells = split /\|/, $sep_line, -1;
    shift @cells; pop @cells;
    s/^\h+|\h+$//g for @cells;
    my @right  = grep { $cells[$_-1] =~ /^-+:$/  } 1..@cells;
    my @center = grep { $cells[$_-1] =~ /^:-+:$/ } 1..@cells;
    # Minimize dashes so separator width doesn't inflate column widths
    $$blockref =~ s{$SEP}{ ${^MATCH} =~ s/:?-+:?/-/gr }mpe;
    (\@right, \@center);
}
```

   - Finds separator line via `$SEP` pattern (each cell requires at least one `-`); all quantifiers are possessive, `/n` for non-capturing `()`
   - Splits cells with `split /\|/, $sep_line, -1` (the `-1` limit preserves trailing empty fields from the final `|`)
   - Detects `:---:` (center) and `---:` (right) patterns; `:---` and `---` are left-aligned (default, no option needed)
   - Returns raw 1-based column numbers as `(\@right, \@center)` — caller applies offset and builds option strings
   - Minimizes dashes and strips colons (`s/:?-+:?/-/gr`) to prevent separator width from inflating column widths
   - Requires App::ansicolumn >= 1.61 (1.55 for `--table-right`, `--table-center`, `--table-remove`, `--item-format`, `--padding`; 1.58 for `-w` table fitting and `--cell` in table mode; 1.5801 gives width that wrapped columns leave unused back to the other wrapped columns; 1.59 for `--table-wrap-mark` and `--table-cell-mark`; 1.60 for `--table-head` and cell marks limited to wrapped columns; 1.61 for its own rc file when called from greple, with Getopt::EX 3.04; the md module stops it from reading that rc file with Getopt::EX 3.05, see below)

**Cell wrapping** (`table_width`, `table_cell`): when `table_width > 0`, `-w $table_width` is appended and ansicolumn fits the table into that width. Columns that fit are untouched; over-wide columns share the remaining width equally (water level, floor 4) and their cells are wrapped by `Text::ANSI::Fold` (word boundary, kinsoku, run-in margin). The run-in margin and the width that word boundaries leave are given back to the columns when unused (by ansicolumn after 1.68), so the table is as wide as the budget allows. In trim mode each column costs `content + 2` (item format) plus 1 per separator, so the budget is `table_width - (n-1)`. `table_cell` is converted from `0:10:<20` to `0,10,<20` and passed as `--cell`; in non-trim mode `0,` is prepended for the phantom first column. `table_wrap_mark` (default empty; the `markwrap` theme sets `›` U+203A) is passed as `--table-wrap-mark`; ansicolumn puts it at the start of the second and later lines of a wrapped cell in place of the item-format pad, so column widths do not change. Empty disables it. `table_cell_mark` (default empty; the default theme `markcell` sets `‣` U+2023) is passed as `--table-cell-mark` together with `--table-head 2` (App::ansicolumn >= 1.60): ansicolumn marks the first line of every non-empty body cell in the columns that have a wrapped cell, and leaves the two header rows (the header and, to ansicolumn, the separator row of `-` cells) alone, so `format_table` has nothing to undo before `fix_separator`.

2. **Column alignment** — `call_ansicolumn()` invokes `App::ansicolumn::ansicolumn()` via `Command::Run` (same pattern as the tee module's `call()` function):
   - `-rs '\s*\|\s*'` (trim) or `-s '|'` (non-trim): Input separator
   - `--item-format=' %s'` (trim only): a space at the left of each cell, where the marks are put, and `table_gap` - 1 spaces at its right (none by default, in every style)
   - `--table-remove=1,-0` (trim only): Remove leading/trailing empty columns
   - `--padding` (trim only): Pad last column to full width
   - No option is given for the right end: since App::ansicolumn 1.70 (`--table-tight`, the default) the pad at the right end, from `--item-format`, is not counted when the table is fit into `-w`, and is left out when the table does not fit the width with it. The text of the last column can then go up to the right end, where the margin of the page follows, and a line with a character run in (`。`) fits a width less by one. A table which fits with the pad keeps it, so narrow tables do not change. All styles; the left pad stays, because the marks use it. No style has a right pad by default (`table_gap=1`), so this has an effect only with `table_gap` of 2 or more
   - `-o $sep`: Output separator (`│` when rule is enabled, `|` otherwise)
   - `-t`: Table mode (auto-determine column widths)
   - `--cu=1`: Column unit (minimum column width)
   - `--table-right=N`: Right-align specified columns
   - `--table-center=N`: Center-align specified columns

3. **Separator fix** — `fix_separator()` converts separator lines to box-drawing characters, handling optional leading/trailing border separators:

```perl
sub fix_separator {
    my ($text, $sep) = @_;
    my $sep_re = $sep eq "\x{2502}" ? "\x{2502}" : '\\|';
    $text =~ s{^(\h*?)($sep_re)?((?:\h*-+\h*$sep_re)*\h*-+\h*)($sep_re)?(\h*?)$}{
        my($pre, $left, $mid, $right, $post) = ($1, $2, $3, $4, $5);
        if ($sep eq "\x{2502}") {
            ($pre  =~ tr[ ][\x{2500}]r)
            . (defined $left  ? "\x{251C}" : '')
            . ($mid =~ tr[\x{2502} -][\x{253C}\x{2500}\x{2500}]r)
            . (defined $right ? "\x{2524}" : '')
            . ($post =~ tr[ ][\x{2500}]r)
        } else { ... }
    }xmeg;
    $text;
}
```

   - Leading/trailing `$sep_re` are optional (`?`) — trim mode removes border columns, so separators may not have leading/trailing `│`
   - `$pre`/`$post` capture surrounding whitespace (from `--padding`), converted to `─` in rule mode
   - Rule mode: `│` → `┼`, spaces/dashes → `─`, borders `├`/`┤` only when present
   - Non-rule mode: spaces → `-`, borders `|` only when present

Config parameters from mdee:
- `fold=1`: Enable text folding (default disabled in md module)
- `fold_width=$width`: Fold width in columns
- `fold_runin=$runin`, `fold_runout=$runout`: Run-in and run-out widths for the folded lines, the same values mdee gives to nup (default 4, as in ansifold and in the md module)
- `table=1`: Enable table formatting (default enabled in md module)
- `table_trim=1`: Enable cell whitespace trimming (default enabled in md module)
- `rule=1`: Enable box-drawing characters (default enabled in md module)
- `table_style` (from `--table-style`, `--ts`; the default `lattice` is not passed, and mdee turns `pipe`, its older name, into `lattice`; the md module takes both): `lattice` has column separators. `3line` and `simple` have none: `format_table` formats the block as in rule mode, so that `fix_separator` puts `┼` at the column boundaries and the header rule stays per column, then blanks `│ ┼ ├ ┤` to spaces. `3line` adds a `─` rule of the table's visible width (`ansi_width` of the first line) above and below; `simple` adds a copy of the header rule below, as in `pandoc -t ansi`. With `rule=0` these rules are drawn with `-`. The name `grid` is left for a future style with an outer frame, as in Pandoc's grid tables.
- `table_width=$table_width`: Fit tables into the table width, the fold width or, with tables kept intact, the fold width plus the run-in width but one (passed whenever fold is enabled); over-wide columns are wrapped by ansicolumn (`-w`). `0` disables.
- `table_cell=SPEC`: Per-column widths for ansicolumn `--cell`, colon-separated (`0:10:<20`) because commas separate config parameters; md module converts to commas and prepends `0,` in non-trim mode for the phantom first column. Not passed by mdee; set via `--config`.
- `table_wrap_mark=STRING`: Mark for continuation lines of wrapped cells (default none; the `markwrap` theme sets `›` U+203A).
- `table_cell_mark=STRING`: Mark for the first line of every body cell in a column that has a wrapped cell (default none; the default theme `markcell` sets `‣` U+2023). Passed with `--table-head 2` so the header and separator rows are not marked.
- `table_runin=2`, `table_runout=2`, `table_boundary=word`, `table_linebreak=all`: How wrapped cells are folded. Always passed to ansicolumn as `--runin`/`--runout`/`--boundary`/`--linebreak`, so the intent is visible in the command line. In table mode these options are used only for the cells. Kept apart from mdee's `--runin`/`--runout`, which are for nup's pane folding.
- **User rc files**: `finalize()` calls `no_user_settings(qw(ansicolumn ansifold))`, which adds the two names to `GETOPTEX_NO_USER_SETTINGS` (Getopt::EX >= 3.05; names already there are kept, `1`/`*` is left alone). Getopt::EX::Long then skips `~/.ansicolumnrc` and `~/.ansifoldrc` when the two are called as functions (Command::Run nofork) and, because the variable is inherited, also when the tee module runs ansifold in fork mode. nup runs in its own process from mdee, so the user's `~/.ansicolumnrc` still applies to the pane folding. `t/06_user_settings.t` checks this with rc files that would pad folded lines and mark table cells; `t/05_table_wrap.t` still sets `HOME` to an empty directory.
- Color labels (e.g., `h1=RD`): Override default colors (pre-declared in `Config->new()` with `undef`, applied in `setup_colors()` before `${base}` expansion)

### Paragraph Refill (md module)

`--refill` (`-r` reverses the default, resolved after the themes, each time it is given, when neither `--refill` nor `--no-refill` is given; config `refill=1`; `default[refill]` in config.sh; off by default) joins the lines of each paragraph in the original text. mdee does not decide itself which lines form a paragraph: `refill()`, called first in `begin()`, asks `App::Greple::md::Blocks` (`blocks($text, parser => $config->{refill_parser})`) for the line ranges of the `Para` and `Plain` blocks. The module has three parsers: `cmark`, the CommonMark module (libcmark, in process, 0.001 s for README.md); `mdperl`, Markdown::Perl (pure Perl, a `requires` of this distribution, 0.03 s); and `pandoc` (`pandoc -f gfm+sourcepos+definition_lists -t json` via Command::Run, 0.5 s; `die "refill: pandoc failed"` when it fails). `available()` lists the ones that work in that order, and `blocks()` takes the first unless `parser` is given. mdee checks beforehand with `check_refill()`, which calls `available()`. cpanfile requires Markdown::Perl and only recommends CommonMark (it needs libcmark and a compiler); pandoc is not a Perl module. CI installs pandoc and libcmark-dev with apt, and cpanm installs the recommends, so all three run there.

- `cmark_blocks()` walks the CommonMark node tree and takes `get_start_line`/`get_end_line` of every paragraph node, with the block-quote depth. libcmark has no GFM tables and no definition lists, so it reports them as paragraphs; `refill_block` keeps their lines apart (table rows by their shape, a definition by its `: ` or `~ ` start).
- `mdperl_blocks()` has no public API to lean on: Markdown::Perl renders HTML only. Its block parser pushes each paragraph line in `_do_paragraph` and closes the paragraph in `_finalize_paragraph`, and keeps the offset of the current line in `last_pos`; the function wraps those two subs with `local *name` while it calls the private `_parse`, counts newlines up to `last_pos` for the line number (incrementally; the parser may step back a line, then it counts from the start), takes the quote depth from `blocks_stack`, and resets the paragraph start whenever the paragraph array was empty before the push (a setext heading takes the lines away without closing). `mdperl_works()` checks that the three private subs exist, so a Markdown::Perl release that renames them drops the parser from `available()` instead of breaking. Tables are parsed as paragraphs (`use_table_blocks => 0`) and YAML front matter as metadata, so the three parsers report the same lines; t/10 checks this.
- `pandoc_blocks()` collects every `data-pos`: pandoc wraps a block in a `Div` whose `data-pos` is `L:C-L:C` (several segments separated by `;` when it consumed markers, as for a list item's continuation lines; a table's segments are not in order), but a block with attributes of its own (`Header`, `CodeBlock`, `Table`, `Figure`) carries it in those attributes (`%attr_index`). An end column of 1 means the block ended on the line before. The end of a block is also cut at the line before the next block that starts below its first line, because a paragraph followed by a horizontal rule or a code fence without a blank line is reported up to that line. `depth` is the number of enclosing `BlockQuote`s.
- `refill()` takes the `Para`/`Plain` blocks from the bottom up (so the line numbers above stay valid) and replaces their lines with `refill_block(\@lines, $depth)`, which joins by `ansi_unfold` of Text::ANSI::Fold (the rules are in its manual), strips `^\h*(?:>\h?){0,$depth}\h*` from the second line on, and keeps the break after a hard break (two spaces or an odd number of `\` at the end of a line; `\\` is an escaped backslash) and before a line that starts with a list marker (`#.` lists are paragraphs to pandoc), is a horizontal rule, looks like a table row (`format_table` takes three such lines as a table, although GFM reads them as paragraph text), or starts a footnote definition (`[^name]:`, also inside a quote; `cmark` and `mdperl` have no footnotes and report consecutive definitions as one paragraph).
- The final line numbers of the joined blocks go to `@refill_lines`. `format_table` records `[start line, lines added]` in `@table_shift`, because wrapped cells and `table_style=simple` change the line count (colorize keeps it); the shift is applied per line, since a range may contain a table (a paragraph line right above and below it). `refill_regions()` is a function pattern in `--fold-by` (`--cm N --le &__PACKAGE__::refill_regions`; `-E` would take `&name` as a regex; greple takes `&name` as a function only in a lexical expression, `--le`/`-x`) and returns one region per joined line, shifted by the tables above it. `{LIST_ITEM}` and `refill_regions` may return the same line; greple folds it once. Both arrays are reset in `begin()` for each file.
- `--autoindent` in `--fold-by` decides the prefix of the continuation lines, with `--keepindent=named` (App::ansifold 1.36): the quote markers are in the named group `(?<q>...)`, with the SGR sequences the `blockquotes` step puts around them, and are repeated on every continuation line; everything else in the match (indent, list marker, definition colon) becomes spaces of the same width, so `> - item` continues as `>   ...`, a list item as `  ...`, and a quoted paragraph keeps its `> `. The `blockquotes` step colors the markers only, not the indent before them, so that `^\h*` before the group matches the indent. The pattern is built in `__DATA__` as `{AUTOINDENT}`, `^[\x20\t]*(?<q>{QUOTE_MARKS})(?:[\x20\t]*{ITEM_MARK}[\x20\t]+|[\x20\t]+)?` (spaces and tabs only, not `\h`, which takes the full-width space U+3000 too: a paragraph starting with one, as in Japanese, is not indented after its first line, as in CommonMark and pandoc), from the defines `{QUOTE_MARKS}` (the markers with their sequences) and `{ITEM_MARK}` (`{LIST_MARKER}` or `{DEF_MARK}`, the mark of a definition in its sequences, which `{DEFINITION}` uses too), which are built from `{SGR}`, `{SGR_END}` and `{LIST_MARKER}` (a define is expanded inside the quoted tee argument too), and every part of it may be empty, so that every line matches and sets its own prefix: by design, ansifold keeps the prefix of the last matching line for the lines that do not match (its `ps axgw | ansifold --autoindent '.*TIME (?=COMMAND)'` example takes the indent from the header line for the whole table), which here would have indented a paragraph folded after a list item.
- `refill_block` keeps the break on both sides of a table-row line and treats a CR before the line break (CRLF file) as part of the line break. `refill()` leaves front matter at the top alone (config `front_matter`, default 1; `0` joins its lines as the parser reports them); the detection is `front_matter()`, and `begin()` keeps its line count in `$front_lines`, TOML (`+++` ... `+++`) and YAML (`---` ... `---` or `...`, not with a blank line right after the opening `---`, as in pandoc): pandoc's gfm reader takes TOML as a paragraph, and libcmark takes YAML as paragraphs and list items (the Qiita CLI front matter has a `tags:` list), while pandoc and Markdown::Perl take YAML as metadata. A block that starts inside the front matter is cut at its end, because libcmark runs a paragraph on past a closing `...`.
- When fold is off (filter, raw, `--no-fold`) a joined paragraph is one long line.
- Tests: `t/08_refill_join.t` (unit tests of `refill_block`, no parser needed), `t/10_blocks.t` (both parsers give the same lines on edge cases) and `t/09_refill.t` (greple runs, repeated for each parser that `available()` returns; `skip_all` without one). `t/01_mdee.t` checks the option with a `pandoc` stub that fails and a `CommonMark.pm` that dies, put ahead in PATH and PERL5LIB.

### Field Visibility with --show Option

The `--show` option controls field visibility using a hash type with callback:

```bash
declare -A show=()

declare -A OPTS=(
    [         show |   %!          # field visibility   ]=
)

show() {
    local arg=$2 key val
    if [[ $arg == *=* ]]; then
        key=${arg%%=*} val=${arg#*=}
    else
        key=$arg val=1
    fi
    if [[ $key == all ]]; then
        for k in "${show_fields[@]}"; do
            show[$k]=$val
        done
    fi
}
```

- `%!`: Hash type with callback
- Callback receives `($optname, $arg)` - parse key=value from `$arg`
- `all` is special: sets all fields to the given value
- Order matters: `--show all= --show bold` disables all, then enables bold
- Individual key=value is automatically handled by getoptlong.sh

In `run_greple()`, show values are passed to the md module:

```bash
for name in "${!show[@]}"; do
    [[ $name == all ]] && continue
    md_opts+=(--show "${name}=${show[$name]}")
done
```

The md module's `active()` function checks show flags and skips regex substitutions entirely for disabled fields.

### Emphasis Patterns (CommonMark)

Bold/italic/strike patterns use `$SKIP_CODE` as first alternative to skip code spans. Named captures `(?<m>...)` (markers) and `(?<t>...)` (content) with `\g{m}` backreference prevent mixing (`**...__`).

- `$US_OPEN` (`(?<![\\\w])`, or right after `\e[m`/`\e[K`) / `(?!\w)`: Word boundaries for `_`/`__`/`___` (prevents `foo_bar_baz`); the end of a sequence of color counts as a boundary, because a span colored before (`**x**_H_`, `` `c`_d_ ``) ends with the letter of `\e[m` or `\e[K`, which `\w` would take as a word (fixed 2026-11-30; pandoc reads both as emphasis)
- `(?<!\*)` / `(?!\*)`: Distinguishes `*italic*` from `**bold**`
- `flanking($delim)`: returns the opener and closer patterns of `*` or `**`, left-flanking and right-flanking as in CommonMark (so `L*=50, a*=68` is not italic, while `2*3*4` is), or by the markdown-cjk-friendly rules with `cjk_friendly=1`; see "Flanking Rules and Japanese Text" under Limitations
- `mark_color($type, $text)`: Uses `${type}_mark` if in colormap, falls back to `emphasis_mark`
- `/p` flag with `${^MATCH}`: Safe alternative to `$&` (used by `$SKIP_CODE`)

### OSC 8 Hyperlinks

Links are converted to OSC 8 terminal hyperlinks. Three types (in processing order): `image_link` (`[![alt](img)](url)`), `image` (`![alt](img)`), `link` (`[text](url)`). Each is colored, wrapped in OSC 8, and protected. Disable with `config(osc8=0)`.

URL encoding: `uri_escape_utf8($url, "^\\x20-\\x7e")` — escapes only non-ASCII, preserving `:`, `/`, etc.

#### Code Span Pattern and `(*SKIP)(*FAIL)` Protection

`$CODE` matches code spans (named captures `_bt`, `_content`). `$SKIP_CODE = qr{$CODE (*SKIP)(*FAIL)}` is used as first alternative in link/emphasis substitutions to skip code spans. Named captures required — `$SKIP_CODE` consumes `$1`. Link pattern retains `(?<![!\e])` for image prefix and protect placeholder.

#### Link Text Matching Pattern

`$LT = qr/(?:`[^`\n]*+`|\\.|[^`\\\n\]]++)+/` — three branches: backtick-span (allows `]` inside), backslash-escape (`\]`), any other char. Possessive quantifiers prevent backtracking.

### Notes

A note is the meta information of a block, which is not a part of the text: `note_lines(KIND, WIDTH, LABEL, LINES)` puts it in a box of `box_lines` as wide as the fold width (or the terminal), of the border style of config `note.KIND` (`none` for no border), with LABEL on its top, in the color label of the kind in `%NOTE_COLOR`: `error` (`message`, `shadow-box`; what a command said, with its name on the top) and `source` (`source_note`, `L10` / `L15`, `box`). With `diagram_source=0` (default 1), the code block of a diagram drawn is replaced by the note of `source`, labelled with the type (`mermaid`, also for the attributes of pandoc), with what only the code says (`source_lines`: the `caption` of the attributes of pandoc, and `caption()` of `App::Greple::md::Mermaid`, `accTitle` and `accDescr`, which are not drawn; front matter `title:` is drawn and is not taken), and the rows of the image go below it by the same code as below the code block; with nothing to say, the label alone on the top of an empty box (drawn with a line `x` and its middle left out, as ansicolumn leaves out a blank line), so that it is seen where the code was. With `intact=image` the lines of the note are joined by GS into one line and the rows into another, so that the rows may go to the next pane while the note stays: the note is not a caption of the image, but the mark of where its source was, for a later version that may float diagrams to the next page. The refill lines are shifted by the lines of the note less those of the block. Another type of diagram would give its own `caption()` and label.

### Omit

Config `omit` (colon separated, checked in `finalize()`) leaves parts out of the text, for the `clean` theme (`diagram_source=0 image_source=0 omit=comment:front_matter`), which leaves out what is not seen in the document rendered. `image_source=0` puts the rows of an image shown in place of its line (`image_blocks`), with no note, because the image is shown where its line was; the lines below go up by one, or none with `intact=image`. `front_matter`: `begin()` removes it and the empty lines after it before `refill()`, so that nothing else has to count its lines (`$front_lines` is 0). `comment`: `omit_comments()`, at the start of the `comments` step (after `code_blocks`, so that a comment in a code block is a placeholder), removes a comment that starts a line and ends one (`(?s:(?!-->).)*?`, so that the match does not run on to a later `-->`), with the empty line after it when the line before it is empty or it is at the top, so that no two empty lines are left; a comment with text after it on its line stays. The lines are counted in `restore()`d text, and the refill lines below are shifted up by `shift_refill_lines`, as for the rows of a diagram.

### Size of Images

The imaging model follows the web (checked 2026-11-30): a browser shows an image at one pixel to a CSS pixel (a point on macOS) by default, the same on a Retina display and on others, and takes `srcset 2x`, `<img width>` and the EXIF resolution of JPEG as its density (not PNG pHYs); terminals (kitty, Ghostty, WezTerm, iTerm2 since 3.2) put a pixel of an image on a pixel of the screen, so an image is half as large on a Retina display. In a terminal the font is the zoom of the user, so Text::ANSI::Image 0.06 counts the cells of an image by a fixed cell of 8x17 pixels of the image (`@CELL`, about a character of a web page of 16 CSS px; `TERM_CELLSIZE` or the `:WxH` of `term` changes it), never by the pixels of the screen that the tty tells: an image takes as much of the width of the text as on GitHub, grows with the font, is drawn finer on a Retina display (the image is sent at full resolution, reduced no further than twice the pixels of the screen in its cells), and the output (cells, pages of nup) is the same on any display and font. The `width`/`height` of an HTML `<img>` are passed as `size`, in CSS pixels. On the way: 0.04 asked iTerm2 for the cell in points (`ReportCellSize`) and took every image as one of high resolution (`$DENSITY` 2), which halved an image of no size given; 0.05 took a pixel as a point (`$DENSITY` 1), which kept the image the same physical size when the font changed. Both mixed the display into the size of the image, and 0.06 removed the query, `shellenv` and the scale of the screen from osascript.

### Images on the Alternate Screen of less

Ghostty, kitty and iTerm2 3.7.10 or later keep the images of the kitty graphics protocol for each screen (kitty: `main_grman` and `alt_grman` in `kitty/screen.c`; Ghostty: `kitty_images` of `Screen`), and a command goes to the screen shown, with no key for the other: the images that greple sends before less switches to the alternate screen are not seen there. The spec says only that the images of the alternate screen are cleared when it is switched to. (mdee once took iTerm2 to show them there, and a diagram was seen in it only with `LESS=-X`.) With less 715 and a terminal that tells by `probe` of Text::ANSI::Image 0.07 that it takes the images, the sequences which send each image are put in its rows (`--image-inline`, `image_inline=file` when the terminal reads files of this machine, `data` when not, or `rows`; less passes them on with `_*` in `LESSANSIOSCCHARS` and `0` in `LESSANSIOSCALLOW`), so that they are sent whenever the rows are shown. Otherwise (an older less, or `--image-inline=none`), with images and a pager (nup or `-p`), the md module gets `image_resend=FILE`, and `Text::ANSI::Image` (0.03, `resend`) appends to it the sequences which send the images again by the paths of their files (`t=f`, or `t=t` for a PNG made by sips or ImageMagick, kept for the terminal to remove). mdee runs greple first, into a file, and sets `LESS_TERMCAP_ti` to the string of the user or `tput smcup`, followed by those sequences, before the rest of the pipeline reads that file: less sends it when it switches to the alternate screen (less 713; `LESS_TERMCAP_xx` overrides any termcap capability). The images are still sent to the screen shown, for `less -F`, which sends no `ti` when the text fits in the screen. ansicolumn of nup reads all its input before it shows any, so nothing is shown later; with `-p`, less starts when greple has ended. `-n` shows the pipeline without this. Checked in kitty, Ghostty and cmux with a script (`LESS_TERMCAP_ti` with an APC of `t=f`).

### Mode Detection with [Getopt::EX::termcolor](https://metacpan.org/pod/Getopt::EX::termcolor)

Terminal background luminance (0-100) is detected via OSC 11 query. Luminance < 50 → dark mode, ≥ 50 → light mode.

When `TERM_LUMINANCE` is set, `detect_terminal_mode` uses it and does not run the query. `t/01_mdee.t` sets it to 100, because the reply of a busy terminal can arrive after termcolor's 0.1 s timeout and then shows up as typed input (`^[]11;rgb:...`).

### [Getopt::Long::Bash](https://metacpan.org/pod/Getopt::Long::Bash) (getoptlong.sh)

Option parsing uses getoptlong.sh from Getopt::Long::Bash module.

#### OPTS Array Format

```bash
declare -A OPTS=(
    [&REQUIRE]=0.7.1 [&USAGE]="$USAGE"
    [  option | o  :  # comment  ]=default
)
```

Key format: `option_name | short_opt  spec  # comment`

- `option_name`: Long option name (becomes variable `$option_name`)
- `short_opt`: Single character short option
- `spec`: Option specification
- `# comment`: Description for help

#### Option Specifications

|Spec|Type|Description|
|-|-|-|
|(empty)|Boolean|Flag, sets variable to 1. `--no-` prefix supported.|
|`!`|Callback|Calls function with same name as option|
|`+`|Incremental|Counter, increases with each use|
|`:`|Required arg|Requires argument value|
|`:=i`|Integer|Requires integer argument|
|`?!`|Optional+Callback|Optional argument with callback|
|`%`|Hash|Hash variable, `--opt key=value`|
|`%!`|Hash+Callback|Hash variable with callback|
|`:>array`|Array append|Appends `--option=value` to named array|
|`@`|Array|Array variable, supports comma-separated values|

#### Special Keys

- `[&REQUIRE]=version`: Minimum getoptlong.sh version
- `[&USAGE]="..."`: Usage message for --help
- A function with the same name as an option is called only when the spec has `!` (`@!`, `%!`, `:!`); without it, the function is left alone
- Invocation: `. getoptlong.sh OPTS "$@"`

## Limitations

### Lines Added by Colorize with `--refill`

`refill_regions()` takes the line numbers from `refill()` and corrects them only for the lines that `format_table` adds (`@table_shift`); it assumes that `colorize()` keeps the line count. A color label with a function that adds lines, such as the `fatchap` theme (`h1=+;sub{"#\n$_\n#"}`), breaks this: below each such h1 the regions are off by two lines, so a joined paragraph may stay unfolded (`nup` then folds it without the indent) and another line may be folded instead. The text itself does not change. This stays as a limitation: the `headings` step cannot count lines cheaply, because code blocks are protected as one placeholder at that point (only the heading line is restored), headings are processed from h6 to h1, and a fix there would not cover other labels. The `fatchap` theme sets `default[refill]=` so that the default does not run into this, while `-r` on the command line still works; `refill` is resolved from `default[refill]` after the theme files for this reason. Other `default[...]` keys are resolved before the themes, so setting them in a theme has no effect.

### Blocks inside Block Quotes

A block quote is recognized by its `>` markers only: they are colored and a long quote line is folded with the markers repeated. Headings, lists, code fences and other blocks inside a quote are not recognized (the heading, list and fence patterns are anchored at the start of the line), so a heading in a quote is not colored, a list item in a quote is not folded as a list item, and a code fence in a quote does not protect its contents. In the Markdown files at hand such quotes are rare (no headings, few lists), so this stays as it is. `--refill` is not affected: the parser reports the paragraphs inside the quote correctly.

### Definitions and Captions of Tables

The `definitions` step takes a term of one line between blank lines (or at the start) and a `: ` or `~ ` line below it as a definition, by the shape of the lines only. pandoc writes the caption of a table the same way (`: caption`, before or after the table), and tells it by the table next to it. A caption after a table is not taken, because the line above it is a row of the table; one before a table, with a paragraph of one line above it, is taken as a definition and its colon is colored. mdee does not know simple and other tables of pandoc, so this stays as it is; `~` is never a caption, so a definition written with `~` is never mistaken for one.

### HTML Comments

Only HTML comments starting at the beginning of a line are highlighted. Inline comments are not matched to avoid conflicts with inline code containing comment-like text (e.g., `` `<!-->` ``).

### Emphasis (Bold/Italic)

Emphasis patterns do not span multiple lines. Multi-line bold or italic text is not supported.

`***bold italic***` and `___bold italic___` are supported as a combined pattern (processed before bold and italic, result is `protect()`ed). Other nested forms (e.g., `**bold _italic_**`) are not supported.

#### Flanking Rules and Japanese Text

[CommonMark 0.31.2](https://spec.commonmark.org/0.31.2/#emphasis-and-strong-emphasis) lets `*` open emphasis only when it is *left-flanking*: not followed by whitespace, and either not followed by punctuation or preceded by whitespace or punctuation; a closer must be *right-flanking*, the mirror image. Its punctuation is Unicode punctuation and symbols (`P` and `S` categories), so `「 」 。 、 （ ）` count as punctuation as much as `=` does.

Japanese has no spaces between words, so a `*` often stands between a kanji and a bracket, or between a full stop and a kana, and the spec then refuses it, as it refuses `L*=50`. pandoc (`-f commonmark` and `-f gfm`) renders these as written (checked 2026-11-06); GitHub follows the same spec (GFM) but was not checked:

| Text | CommonMark (default) | `cjk_friendly=1` |
|---|---|---|
| `L*=50, a*=68` | not italic | not italic |
| `日本語の*強調*です` | italic | italic |
| `日本語の*「強調」*です` | not italic | italic |
| `日本語の*強調。*です` | not italic | italic |
| `日本語の**「強調」**です` | not bold | bold |

mdee follows CommonMark by default because it is also used to check text that pandoc will process: emphasis that mdee shows and pandoc does not would hide the mistake. Before 2026-11-06 mdee had no flanking rules at all; `L*=50, a*=68` in the Term::ANSIColor::Concise manual was shown with `=50, a` in italic and the two `*` hidden.

[markdown-cjk-friendly](https://github.com/tats-u/markdown-cjk-friendly) ([specification](https://github.com/tats-u/markdown-cjk-friendly/blob/main/specification.md), [CommonMark issue #650](https://github.com/commonmark/commonmark-spec/issues/650)) is one person's proposal of amendments, not part of CommonMark. `cjk_friendly=1` (`mdee --config cjk_friendly=1`, or `md_config+=(cjk_friendly=1)` in config.sh) takes its rules for `*` and `**`: CJK punctuation does not count as punctuation, and a CJK character on the other side is as good as whitespace. A CJK character is one whose East Asian Width is W, F or H and that is not an emoji by default (`Emoji_Presentation`; left out on a perl without the property), or Hangul. The variation selector parts of the proposal are not implemented. `flanking()` builds the opener and closer patterns from the config each time the step runs.

The effect on existing text: in the Markdown files under `~/Git/tecolicom` (2026-11-06) 346 `**...**` spans in 132 files (worktree copies included) are bold without the rules and not bold with CommonMark's. In 216 the delimiter is next to CJK punctuation (`。` 135, `「` 28, `）` 23, `」` 22, `、` 6); in 111 it is next to `-`, as in the Chinese README files of greple modules (`使用**--xlate-fold**选项`). With `cjk_friendly=1` these are bold again, the `-` cases because a CJK character is on the other side. Two of them are in Zenn articles not yet published (`gomi-rule-limit.md:216`, `gomi-course-merger-border.md:128`); zenn.dev does not show them in bold either (checked by the author, 2026-11-06). `*` alone is rare in that position (`*（` once).

`***` (`bold_italic`), `_` and `__` do not use `flanking()`; `_` and `__` keep their word-boundary rule.

Links and code spans are `protect()` placeholders when the emphasis steps run, so `flanking()` takes the start of a placeholder (`\e[256m`) and its end (`\e[m`) as punctuation, standing for the `[`, `)` and backticks around them in the text: `**[link](url)**も` is not bold, as in CommonMark. CommonMark pairs a closer with the nearest opener before it (the delimiter stack); the bold pattern does the same by not letting the content contain an opener, so in `**C#**や**F#**は` only `や` is bold, the `**` after `#` being able to open only.

Checked on 2026-11-06 against markdown-it 14 with and without markdown-it-cjk-friendly, on the 139 lines of the proposal's `testcases/*.md` (strong, korean, non-bmp, pseudo-emoji, gfm-non-cjk) and a few of our own: the emphasized spans agree in both modes, except for variation selectors after a CJK character (`葛󠄀**(…)**城市`, 4 lines; not implemented), backslash escapes (`` \` ``, not processed by mdee) and the nesting order of `***x***` (italic inside bold or bold inside italic, same look).

### Links

Link patterns do not span multiple lines. The link text and URL must be on the same line.

Link text matching uses `` (?:`[^`\n]*+`|\\.|[^`\\\n\]]++)+  `` to handle:
- `]` inside backtick-quoted text (e.g., `` [`init [CONFIGS...]`](#url) ``) — deviates from CommonMark spec (which terminates `]` even inside code spans) but matches GitHub rendering
- Backslash-escaped `\]` (e.g., `[foo\]bar](#url)`) — per CommonMark spec, `\]` does not terminate link text

By default, inline code and emphasis inside headings are not processed
(headings get uniform color). Links are always processed as OSC 8
hyperlinks. With `--heading-markup` (`--hm`), all inline formatting
is visible within headings via cumulative coloring. Specific steps
can be selected: `--hm=bold:italic` processes only bold and italic
inside headings.

Reference-style links (`[text][ref]` with `[ref]: url` elsewhere) are not supported.

### Indented Line Folding (TODO)

Lines starting with whitespace are not currently folded. Adding `^\h+.*\n` to the fold target would enable autoindent-aware wrapping, but the following issues must be resolved first:

1. **Pandoc non-pipe tables**: Simple tables, grid tables, and multiline tables use lines starting with spaces/dashes. These would be incorrectly folded. Pandoc table detection and exclusion is needed before enabling indented line folding.

2. **List continuation lines**: Indented continuation lines (without list markers) may be intentionally formatted across multiple lines. Folding them would merge separate items.

The `autoindent` pattern in the md module's `--fold-by` option already includes `|^\h+` in preparation. The `--exclude` mechanism in the option definition handles code blocks, comments, and tables.

### OSC 8 Hyperlinks

OSC 8 hyperlinks require terminal support. Compatible terminals include iTerm2, Kitty, WezTerm, Ghostty, and recent versions of GNOME Terminal. Apple's default Terminal.app does not support OSC 8.

When using `less` as pager, version 566 or later is required with `-R` option.

## Build & Release

This project uses Minilla. See global CLAUDE.md for release instructions.

```bash
minil build    # Build and update generated files
minil test     # Run tests
minil release  # Release (interactive)
```

