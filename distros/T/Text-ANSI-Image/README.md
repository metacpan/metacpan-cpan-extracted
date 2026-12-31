[![Actions Status](https://github.com/tecolicom/Text-ANSI-Image/actions/workflows/test.yml/badge.svg?branch=main)](https://github.com/tecolicom/Text-ANSI-Image/actions?workflow=test) [![MetaCPAN Release](https://badge.fury.io/pl/Text-ANSI-Image.svg)](https://metacpan.org/release/Text-ANSI-Image)
# NAME

Text::ANSI::Image - images as lines of text for the terminal

# SYNOPSIS

    use Text::ANSI::Image;

    my $img = Text::ANSI::Image->new or exit;   # no method for the terminal
    print "$_\n" for $img->rows('logo.png', width => 40);
    $img->flush;

# VERSION

Version 0.10

# DESCRIPTION

<div>
    <p><img width="602" src="https://raw.githubusercontent.com/tecolicom/Text-ANSI-Image/main/images/ansipic.png"></p>
</div>

This module draws an image in a terminal as lines of text.  The lines
can be laid out, folded around, paged and scrolled like any other
text: put in columns by [ansicolumn(1)](https://metacpan.org/pod/App%3A%3Aansicolumn), shown by
`less`, and they stay with the text around them.

How the lines are made is the _method_.  Each method is a module
`Text::ANSI::Image::`_NAME_.  The one of this distribution is:

- `kitty`

    The Unicode placeholders of the kitty graphics protocol.  Each cell
    of the image is the character U+10EEEE, with its row and column as
    combining characters and the id of the image as the foreground
    color.  The image itself is sent to the terminal once, by **flush**,
    or in the rows (see **inline**), and the terminal draws it in the cells, in its full resolution.
    kitty, Ghostty and iTerm2 3.7.3 or later support it, and herdr with
    its `kitty_graphics` on.

PNG, JPEG, GIF and SVG files are shown.  The type is detected from the
content, not the name of the file.  The `kitty` method sends PNG; a
JPEG or a GIF is converted to PNG by `sips` (macOS) or ImageMagick,
and is not shown without them.  An SVG is drawn as a PNG, as fine as
its cells need, by `rsvg-convert` of librsvg, and is not shown without
it: `sips` leaves out the images in an SVG.  It takes only the files in
the directory of the SVG and below, nothing from the network, and runs
no script; the text of `foreignObject` is not drawn.  A compressed SVG
(`.svgz`) is not shown.  A PNG much larger than the room is
reduced by the same tools to send less data, or sent as it is without
them.

# METHODS

- **new**(_OPTIONS_)

    Returns an object of a method.  The options are:

    - **method** => _NAME_

        The method: `kitty`, or `auto` (the default), the first method in
        `@Text::ANSI::Image::METHODS` which the terminal supports.  With
        `auto`, **new** returns `undef` when the terminal supports none.  An
        unknown name dies.

    - **term** => _COLS_**x**_ROWS_\[**:**_W_**x**_H_\]

        The size of the terminal, in columns and rows, and the pixels of an
        image which a cell takes.  By default the columns and rows are read
        from `/dev/tty`, and a cell takes 8x17 pixels, or
        **TERM\_CELLSIZE**; see ["ENVIRONMENT"](#environment).

    - **tty** => _FILE_

        Where the data of the images is sent by **flush** (default:
        `/dev/tty`).

    - **width** => _N_, **rows** => _N_

        The most columns and rows that an image may take (default: the
        terminal width, and its height but four lines).

    - **types** => \[ _TYPE_, ... \]

        The types of images shown: `png`, `jpeg`, `gif` and `svg`
        (default: all).

    - **osc** => _BOOL_

        Put a private OSC at the beginning of each row, which tells the id of
        the image, its size in cells and the absolute path of the file, for a
        program which draws the image itself where its cells are, as
        [ansi2pdf](https://github.com/tecolicom/App-ansi2pdf) does (default:
        off; `kitty` only).  Terminals ignore it:

            ESC ] 7771 ; i=ID,c=COLS,r=ROWS ; FILE ESC \

    - **resend** => _FILE_

        **flush** also appends to _FILE_ the sequences which send the images
        again by the paths of their files, which the terminal reads: the file
        of the image as it is (`t=f`), or the PNG made from it, a temporary
        file which is not removed and which the terminal removes after
        reading it (`t=t`) (`kitty` only).  They are short, so that another
        program can send them later: as the initialization string of **less**
        (`LESS_TERMCAP_ti`), after it switches to the alternate screen, where
        the images sent before are not seen in kitty, Ghostty, iTerm2 3.7.10
        or later and herdr, which keep them for each screen.  The terminal
        must be on the same host, and read the files: herdr does not.

    - **inline** => `file` | `data` | `rows`

        Put in the rows the sequences which send the images, in place of
        sending them by **flush** (`kitty` only), so that they are sent again
        whenever the rows are shown: by a pager, after the terminal has let
        the images go to make room for others, or on the alternate screen,
        where kitty, Ghostty, iTerm2 3.7.10 or later and herdr do not show
        the images sent before.
        **flush** sends nothing then, and **resend** is not written.

        - `file`

            The path of the file, at the beginning of the first row: short, but
            the file must be there when the rows are shown, on the host of the
            terminal.  herdr does not read the files: `data` is the way there.  A PNG is sent as it is, however large; a JPEG, a GIF or an SVG,
            which is made PNG in a temporary file, is sent as `data`, or by the
            path of the PNG in **cache**.

        - `data`

            The PNG itself, at the beginning of the first row, made no wider than
            the pixels of its cells, as all of it is sent again whenever it is
            shown.

        - `rows`

            Each row is an image of its own, the pixels of a slice of the image,
            at its beginning, so that a row shows its part without the others.
            Each slice has the shape of a row of the cells, of the screen when the
            tty tells it, so that the terminal fills the row with it: the image is
            padded with transparent pixels to the right and the bottom for it.
            It is made no wider than the pixels of its cells, as all of it is
            sent again whenever it is shown.
            The pixels are made by `sips` or ImageMagick; the image is not shown
            without them, nor an SVG without `rsvg-convert`.  **osc** does not go with it.
            With **cache**, each slice is a PNG file in it, and the row has its
            path in place of the pixels, as with `file`: the rows are short.

        A pager has to pass the sequences on: `less` does with
        `LESSANSIOSCCHARS=]_*` and `LESSANSIOSCALLOW=8,0` (less 715 has
        it): it takes them for OS commands of number 0.

    - **cache** => _DIRECTORY_

        A directory where the files made for **inline** are kept: the slices of
        `rows`, and the PNG of a JPEG, a GIF or an SVG, which `file` sends by its
        path then.  Each is named by the path, the size and the time of the
        image and by its cells, and is made only when it is not there.  They
        are not removed; the terminal reads them whenever the rows are shown.

    - **tmux** => `1` | `file`

        The rows are shown in **tmux** (`kitty` only): the sequences which
        send the images are put in the passthrough sequence of tmux
        (`ESC P tmux; ... ESC \`), which gives them to the terminal outside.
        `allow-passthrough` of tmux (3.3 or later) has to be on for the pane.
        The rows themselves are text to tmux, which draws them again when the
        window is shown again or its panes change; the terminal outside has to
        take colors of 24 bits (`RGB` of `terminal-features`), as the color
        is the id of the image.  tmux shows all on one screen of the terminal,
        so the images sent by **flush** are seen in a pager as well.  `less`
        (716) does not pass on the sequences of **inline** in this form.

        With `file`, **flush** sends the path of a PNG in place of its data,
        and that of the PNG in **cache** for the other types: the data of many
        images takes long to go through tmux.  The terminal outside has to
        read the files.

- **rows**(_FILE_, _OPTIONS_)

    Returns the rows of the image of _FILE_, as lines without newlines,
    or an empty list when it is not shown: the file is not found, not an
    image, of a type not in **types**, or cannot be converted.  **width**,
    **rows** and **types** may be given for this call.  An image is as large
    as its pixels, and not larger than the room.

    **size** => \[ _W_, _H_ \] gives the size of the image in pixels
    of CSS, in place of its pixels, as the `width` and `height` of an
    HTML `<img>`: one of them alone (the other `undef` or 0) keeps
    the aspect ratio.  The image is sent as it is, and the terminal fits
    it to the cells, so that an image with twice as many pixels as its
    size is drawn finer on a Retina display, as `2x` of `srcset` in
    HTML.

- **flush**

    Sends to the terminal what the rows given so far need: the images
    for `kitty`.  Call it before the rows are shown, or soon after.
    With **inline**, it sends nothing, and no **resend** is written.

- **method**

    The name of the method of the object.

- **supported**

    Whether the terminal supports the method, by the environment.  It is
    a class method: `Text::ANSI::Image::kitty->supported`.

- **terminal**

    Columns, rows and the size of a cell in pixels of the terminal.  As a
    class method, it takes _term_ as the argument:
    `Text::ANSI::Image->terminal` reads the size of `/dev/tty`.

- **probe**(_OPTIONS_)

    A class method, which asks the terminal (`/dev/tty`, or **tty**) in
    one round trip, and returns a hash reference:

        { name => 'iTerm2', version => '3.7.10', graphics => 1, file => 1 }

    _name_ and _version_ are those which the terminal tells (XTVERSION),
    when it does; _graphics_ is 1 when it takes the images of the kitty
    graphics protocol, and _file_ when it reads a file of this machine by
    its path, which it does not on another one.  It is undef when there is
    no terminal, or no reply in **timeout** seconds (default: 1).  That the
    terminal takes the images does not tell that it draws the Unicode
    placeholders, which _name_ may.

- **info**(_FILE_)

    Width, height and type of an image file, or an empty list.  Those of an
    SVG are its `width` and `height`, or those of its `viewBox`, in
    pixels of CSS.  It is a
    class method too.

- **cells**(_W_, _H_, _OPTIONS_)

    The columns and rows that an image of _W_ x _H_ pixels takes.

# METHOD MODULES

A method is a module `Text::ANSI::Image::`_NAME_, a subclass of
Text::ANSI::Image, which has:

- **render**(_FILE_, _W_, _H_, _TYPE_, _COLS_, _ROWS_)

    The rows of the image in _COLS_ x _ROWS_ cells.  Required.

- **supported**

    Whether the terminal supports it (default: no).

- **max\_cells**

    The most columns and rows it can draw (default: 0, no limit).

- **flush**

    What is sent to the terminal (default: nothing).

**png** is there for a method which needs a PNG of the image.

# ENVIRONMENT

- **TERM\_CELLSIZE**=_W_**x**_H_

    The pixels of an image which a cell takes (default: 8x17).  The
    numbers may have fractions, as `9.6x19.2`.  The size given by
    **term** is taken over it.

    An image takes as many cells as its pixels divided by this size,
    whatever the display and the font: 8 pixels to a cell is about a
    character of the text of a web page (16 pixels of CSS), so that an
    image takes as much of the width of the text as in a browser.  The
    terminal draws it in the cells, so that it grows with the font, as
    an image of a web page does when the page is zoomed, and it is drawn
    finer when the screen has more pixels than the image needs, as on a
    Retina display.  A larger size makes images smaller.

- **TERM\_SCREEN\_CELL**=_W_**x**_H_

    The pixels of the screen in a cell, for a terminal which does not tell
    them, as in a container of **docker**.  When the terminal tells them,
    it is not used.  It decides how finely an image is drawn, not how many
    cells it takes.

# SEE ALSO

[Terminal graphics protocol, Unicode placeholders](https://sw.kovidgoyal.net/kitty/graphics-protocol/#unicode-placeholders)

[App::mdee](https://metacpan.org/pod/App%3A%3Amdee), which shows the images of Markdown files with it.

[App::ansicolumn](https://metacpan.org/pod/App%3A%3Aansicolumn), [Text::ANSI::Fold](https://metacpan.org/pod/Text%3A%3AANSI%3A%3AFold)

# AUTHOR

Kazumasa Utashiro

# LICENSE

Copyright © 2026 Kazumasa Utashiro.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.
