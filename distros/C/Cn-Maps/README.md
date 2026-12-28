# Cn::Maps

Color groups of US states or counties on a map that still reads in black and
white.

    use Cn::Maps 'plot_states';

    plot_states(
        df          => { 'Sent' => [qw(ID WA)], 'Answered' => ['Oregon'] },
        color       => { 'Sent' => 's1',        'Answered' => 's4' },
        output_file => 'requests.svg',
    );

`plot_states` writes an SVG or a PDF. The outlines are inside the module, so a
map needs no other file and no network. It refuses a pair of colors that a
black-and-white copy would not tell apart.

## Installation

    cpanm Cn::Maps

Or, from an unpacked release:

    perl Makefile.PL
    make
    make test
    make install

It needs Perl 5.14 or later and JSON::MaybeXS. A PDF also needs
[Inkscape](https://inkscape.org) 1.0 or later on the `PATH`.

## Documentation

`perldoc Cn::Maps` has every argument, map and color type.
`perl -MCn::Maps=plot_states -e 'plot_states(help => 1)'` prints a summary.

## License

Cn::Maps is free software under the same terms as Perl itself. The outlines are
from [us-atlas](https://github.com/topojson/us-atlas) 3.0.1, copyright 2013-2019
Michael Bostock, under the ISC license, whose text is in `lib/Cn/Maps.pm`.
