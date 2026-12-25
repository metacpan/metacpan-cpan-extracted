package LoreSite;
use strict;
use warnings;
use File::Path qw( make_path );
use File::Spec;
use JSON::PP ();
use Date::DayOfWeek ();
use Date::DayOfWeek::DataFile qw( read_data_file );
use Date::DayOfWeek::Lore qw( validate_lore );
use LorePod ();

# Builds the website for the traditions (issue #65) from their data files.
# Plain HTML and one CSS file; nothing to run in the browser. tools/build-site
# is the command. Not installed: it is a tool for the people who work on the
# distribution.

our $VERSION = '2.027';

my $METACPAN = 'https://metacpan.org/pod/';
my $GITHUB   = 'https://github.com/rbowen/date-dayofweek';

# Text for HTML: the four characters HTML treats as markup become entities.
sub h {
    my $s = defined $_[0] ? $_[0] : '';
    my %e = ( '&' => '&amp;', '<' => '&lt;', '>' => '&gt;', '"' => '&quot;' );
    $s =~ s/([&<>"])/$e{$1}/g;
    return $s;
}

sub _module { LorePod::pod_module( $_[0] ) }

sub _true {
    my $v = shift;
    return $v ? 1 : 0;
}

# --- reading ---

# All the traditions in a lib directory, name => data.
sub load {
    my $lib = shift;
    # The library may bring its own cycles (Date/DayOfWeek/Cycle).
    unshift @INC, $lib if -d $lib;
    my $dir = File::Spec->catdir( $lib, 'Date', 'DayOfWeek', 'Lore' );
    die "build-site: $lib has no Date/DayOfWeek/Lore directory.\n" unless -d $dir;
    opendir my $dh, $dir or die "build-site: cannot read $dir: $!\n";
    my @names = sort map { /^([a-z0-9_]+)\.json$/ ? $1 : () } readdir $dh;
    closedir $dh;
    my %all;
    for my $name (@names) {
        my $path = File::Spec->catfile( $dir, "$name.json" );
        my $data = eval { read_data_file($path) };
        if ( !$data ) {
            ( my $why = $@ ) =~ s/ at \S+ line \d+\.?\n?\z//;
            die "build-site: $why\n";
        }
        eval { validate_lore( $data, "$name.json", $name ); 1 } or do {
            ( my $why = $@ ) =~ s/ at \S+ line \d+\.?\n?\z//;
            die "build-site: $why\n";
        };
        $all{$name} = $data;
    }
    return \%all;
}

# --- the page frame ---

sub _frame {
    my ( %a ) = @_;    # title, body, root ('' or '../'), heading
    my $root = $a{root};
    return join "\n",
        '<!DOCTYPE html>',
        '<html lang="en">',
        '<head>',
        '<meta charset="utf-8">',
        '<meta name="viewport" content="width=device-width, initial-scale=1">',
        '<title>' . h( $a{title} ) . '</title>',
        qq{<link rel="stylesheet" href="${root}style.css">},
        '</head>',
        '<body>',
        '<header>',
        '<nav>',
        qq{<a href="${root}index.html">Traditions</a>},
        qq{<a href="${root}engine.html">The engine</a>},
        qq{<a href="${root}sources.html">Sources</a>},
        qq{<a href="${METACPAN}Date::DayOfWeek">On MetaCPAN</a>},
        qq{<a href="$GITHUB">On GitHub</a>},
        '</nav>',
        '</header>',
        '<main>',
        $a{body},
        '</main>',
        '<footer>',
        '<p>Built from the data files in Date::DayOfWeek ' . h($Date::DayOfWeek::VERSION) . '. Licensed under the Apache License, Version 2.0.</p>',
        '</footer>',
        '</body>',
        '</html>',
        '';
}

sub _css {
    return <<'CSS';
:root { color-scheme: light dark; --fg: #1b1b1b; --bg: #fbfaf7; --muted: #5b5b5b; --line: #d8d4c8; --link: #1a4f8b; --code: #f0ede4; }
@media (prefers-color-scheme: dark) {
  :root { --fg: #e8e6df; --bg: #17181a; --muted: #a8a69d; --line: #3a3b3e; --link: #8db8ee; --code: #232427; }
}
body { margin: 0 auto; max-width: 52rem; padding: 0 1rem 3rem; font: 1.05rem/1.55 Georgia, "Times New Roman", serif; color: var(--fg); background: var(--bg); }
nav { display: flex; flex-wrap: wrap; gap: 1rem; padding: 1rem 0; border-bottom: 1px solid var(--line); }
a { color: var(--link); }
h1 { font-size: 1.9rem; line-height: 1.2; margin: 1.5rem 0 .5rem; }
h2 { font-size: 1.3rem; margin: 2rem 0 .5rem; border-bottom: 1px solid var(--line); padding-bottom: .2rem; }
h3 { font-size: 1.1rem; margin: 1.2rem 0 .3rem; }
.summary { font-size: 1.15rem; color: var(--muted); margin-top: 0; }
pre, code { font-family: ui-monospace, Menlo, Consolas, monospace; font-size: .92rem; background: var(--code); }
pre { padding: .7rem .9rem; overflow-x: auto; border-radius: 4px; }
table { border-collapse: collapse; width: 100%; margin: .5rem 0 1rem; }
th, td { text-align: left; vertical-align: top; padding: .35rem .6rem; border-bottom: 1px solid var(--line); }
th { color: var(--muted); font-weight: 600; }
dl.facts { display: grid; grid-template-columns: max-content 1fr; gap: .2rem 1rem; }
dl.facts dt { color: var(--muted); }
dl.facts dd { margin: 0; }
ul.sources { padding-left: 1.2rem; }
ul.sources li { margin-bottom: .7rem; }
.grade { font-weight: 600; }
.weak { color: var(--muted); }
footer { margin-top: 3rem; padding-top: 1rem; border-top: 1px solid var(--line); color: var(--muted); font-size: .9rem; }
CSS
}

# --- the pieces of a tradition page ---

sub _paragraphs {
    my $text = shift;
    return map { ( my $flat = $_ ) =~ s/\s+/ /g; '<p>' . h($flat) . '</p>' } grep { /\S/ } split /\n\s*\n/, $text;
}

sub _source_li {
    my $s = shift;
    my @bits;
    if ( defined $s->{url} ) {
        my $label = defined $s->{citation} ? $s->{citation} : $s->{url};
        push @bits, '<a href="' . h( $s->{url} ) . '">' . h($label) . '</a>';
    }
    else { push @bits, h( $s->{citation} ) }
    my @facts;
    push @facts, '<span class="grade">Grade ' . h( $s->{grade} ) . '.</span>' if defined $s->{grade};
    push @facts, ( _true( $s->{opened} ) ? 'Opened.' : 'Not opened.' ) if exists $s->{opened};
    push @facts, h( $s->{note} ) if defined $s->{note};
    my $weak = ( defined $s->{grade} && $s->{grade} eq 'C' ) ? ' class="weak"' : '';
    return '<li' . $weak . '>' . join( '<br>', join( '', @bits ), join( ' ', @facts ) ) . '</li>';
}

sub _example_blocks {
    my ( $name, $e ) = @_;
    my ( $y, $m, $d ) = split /-/, $e->{date};
    my @args = ( $d + 0, $m + 0, $y + 0, "'$name'" );
    my $opts = $e->{options} || {};
    push @args, "$_ => '$opts->{$_}'" for sort keys %$opts;
    push @args, "variant => '$e->{variant}'" if defined $e->{variant};
    my @cmd = ( 'dayofweek', '--lore', $name );
    push @cmd, '--variant', $e->{variant} if defined $e->{variant};
    push @cmd, '--option', "$_=$opts->{$_}" for sort keys %$opts;
    push @cmd, $e->{date};
    my $perl = 'print lore( ' . join( ', ', @args ) . ' ), "\n";  # ' . $e->{text};
    return join "\n",
        '<pre><code>' . h($perl) . '</code></pre>',
        '<pre><code>$ ' . h( join ' ', @cmd ) . "\n" . h( $e->{text} ) . '</code></pre>';
}

sub _rows_table {
    my ( $rows, $data, $order_data ) = @_;
    my @keys = grep { exists $rows->{$_} } LorePod::row_order($order_data);
    return () unless @keys;
    my @t = ( '<table>', '<thead><tr><th scope="col">Day</th><th scope="col">Text</th></tr></thead>', '<tbody>' );
    for my $k (@keys) {
        my @lines = LorePod::row_lines( $rows->{$k}, $data );
        push @t, '<tr><th scope="row">' . h($k) . '</th><td>' . join( '<br>', map { h($_) } @lines ) . '</td></tr>';
    }
    push @t, '</tbody>', '</table>';
    return @t;
}

sub tradition_page {
    my ( $name, $data ) = @_;
    my $module = _module($name);
    my @b;
    push @b, '<h1>' . h( $data->{title} ) . '</h1>';
    push @b, '<p class="summary">' . h( $data->{summary} ) . '</p>' if defined $data->{summary};

    my @facts;
    push @facts, [ Region => $data->{region} ] if defined $data->{region};
    push @facts, [ Era    => $data->{era} ]    if defined $data->{era};
    push @facts, [ Cycle  => $data->{cycle} || 'weekday' ];
    push @facts, [ Wording => _true( $data->{verified} ) ? 'Verified' : 'Not verified' ];
    push @b, '<dl class="facts">', ( map { '<dt>' . h( $_->[0] ) . '</dt><dd>' . h( $_->[1] ) . '</dd>' } @facts ), '</dl>';

    push @b, _paragraphs( $data->{about} ) if defined $data->{about};
    push @b, _paragraphs( $data->{notes} ) if defined $data->{notes};

    if ( defined $data->{full_text} ) {
        push @b, '<h2>The text</h2>', '<pre>' . h( $data->{full_text} ) . '</pre>';
    }

    my @table = _rows_table( $data->{rows}, $data, $data );
    if (@table) {
        push @b, '<h2>Days</h2>', @table;
    }
    if ( @{ $data->{conditions} || [] } ) {
        push @b, '<h3>On particular dates</h3>', '<ul>';
        for my $c ( @{ $data->{conditions} } ) {
            my @when = ( $c->{weekday} );
            push @when, 'the ' . $c->{day} . 'th'               if defined $c->{day};
            push @when, 'month ' . $c->{month}                  if defined $c->{month};
            push @when, 'number ' . $c->{nth} . ' in the month' if defined $c->{nth};
            push @b, '<li>' . h( join ', ', @when ) . ': ' . h( join ' ', LorePod::row_lines( $c->{text}, $data ) ) . '</li>';
        }
        push @b, '</ul>';
    }

    my ( $options, $splits, $variants ) = map { $data->{$_} || {} } qw( options splits variants );
    if ( %$options || %$splits || %$variants ) {
        push @b, '<h2>Options and variants</h2>';
        if (%$options) {
            push @b, '<h3>Options</h3>', '<ul>';
            push @b, '<li>' . h($_) . ': ' . h( join ', ', @{ $options->{$_} } ) . '</li>' for sort keys %$options;
            push @b, '</ul>';
        }
        if (%$splits) {
            push @b, '<h3>Hour</h3>', '<ul>';
            for my $day ( sort keys %$splits ) {
                my $s = $splits->{$day};
                push @b, '<li>' . h($day) . ': before ' . h( $s->{hour} ) . ':00 it is ' . h( $s->{before} ) . '; from then on it is ' . h( $s->{after} ) . '.</li>';
            }
            push @b, '</ul>';
        }
        for my $v ( sort keys %$variants ) {
            my $var = $variants->{$v};
            push @b, '<h3>' . h( defined $var->{title} ? $var->{title} : "The $v variant" ) . '</h3>';
            push @b, '<p><code>variant =&gt; ' . h("'$v'") . '</code></p>';
            push @b, '<p>' . h( $var->{summary} ) . '</p>' if defined $var->{summary};
            my %as = ( %$data, rows => $var->{rows} );
            push @b, _rows_table( $var->{rows}, $data, \%as );
            push @b, '<pre>' . h( $var->{full_text} ) . '</pre>' if defined $var->{full_text};
            push @b, _paragraphs( $var->{notes} ) if defined $var->{notes};
            if ( $var->{sources} ) {
                push @b, '<ul class="sources">', ( map { _source_li($_) } @{ $var->{sources} } ), '</ul>';
            }
            if ( exists $var->{verified} ) {
                push @b, '<p>' . ( _true( $var->{verified} )
                    ? 'The wording of this variant is verified against an opened source of grade A or B.'
                    : 'The wording of this variant is not verified against an opened source of grade A or B.' ) . '</p>';
            }
        }
    }

    if ( @{ $data->{examples} || [] } ) {
        push @b, '<h2>Examples</h2>';
        for my $e ( @{ $data->{examples} } ) {
            push @b, '<p>' . h( $e->{date} ) . ( defined $e->{variant} ? ', variant ' . h( $e->{variant} ) : '' ) . ':</p>';
            push @b, _example_blocks( $name, $e );
        }
    }

    push @b, '<h2>Sources</h2>';
    push @b, '<p>' . ( _true( $data->{verified} )
        ? 'The wording is verified against an opened source of grade A or B.'
        : 'The wording is not verified against an opened source of grade A or B.' ) . '</p>';
    push @b, '<p>Every source found is listed, reliable or not. Grade A is a scholarly or period source that was read. Grade B is a secondary source that names its own sources. Grade C is a popular site, a pointer and not proof.</p>';
    push @b, '<ul class="sources">', ( map { _source_li($_) } @{ $data->{sources} } ), '</ul>';

    push @b, '<h2>Links</h2>', '<ul>',
        '<li><a href="' . $METACPAN . h($module) . '">' . h($module) . ' on MetaCPAN</a></li>',
        '<li><a href="' . $GITHUB . '/blob/main/lib/Date/DayOfWeek/Lore/' . h($name) . '.json">The data file on GitHub</a></li>',
        '<li><a href="' . $GITHUB . '/issues?q=' . _url_encode( $data->{title} ) . '">Tickets about it</a></li>',
        '<li><a href="../index.html">All the traditions</a></li>',
        '</ul>';

    return _frame( title => $data->{title} . ': Date::DayOfWeek', body => join( "\n", @b ), root => '../' );
}

sub _url_encode {
    my $s = shift;
    utf8::encode($s);
    $s =~ s/([^A-Za-z0-9_.~-])/sprintf( '%%%02X', ord $1 )/ge;
    return $s;
}

# --- the index ---

sub index_page {
    my ($all) = @_;
    my @names = sort keys %$all;
    my @b;
    push @b, '<h1>Date::DayOfWeek: weekday traditions</h1>';
    push @b, '<p class="summary">What the weekday of a date has been said to mean, in rhymes, proverbs and sayings, with every source and how much to trust it.</p>';
    push @b, '<p>Date::DayOfWeek gives the weekday of any date by John Conway\'s Doomsday rule, and looks up what a tradition says about that day.</p>';
    push @b, '<pre><code>cpanm Date::DayOfWeek</code></pre>';
    push @b, '<pre><code>use Date::DayOfWeek qw( lore );
print lore( 18, 12, 2026, &#39;birthday&#39; ), &quot;\n&quot;;   # Friday&#39;s child is loving and giving.</code></pre>';
    push @b, '<p>The tradition pages are made from the same data files the module reads, so they cannot disagree with it. See <a href="engine.html">the engine</a> for how, and <a href="sources.html">the sources</a> for where the wording comes from.</p>';

    push @b, '<h2>All the traditions</h2>', '<table>',
        '<thead><tr><th scope="col">Tradition</th><th scope="col">Region</th><th scope="col">Era</th><th scope="col">Cycle</th><th scope="col">Wording</th></tr></thead>',
        '<tbody>';
    for my $n (@names) {
        my $d = $all->{$n};
        push @b, '<tr><th scope="row"><a href="traditions/' . h($n) . '.html">' . h( $d->{title} ) . '</a></th>'
            . '<td>' . h( defined $d->{region} ? $d->{region} : '' ) . '</td>'
            . '<td>' . h( defined $d->{era} ? $d->{era} : '' ) . '</td>'
            . '<td>' . h( $d->{cycle} || 'weekday' ) . '</td>'
            . '<td>' . ( _true( $d->{verified} ) ? 'Verified' : 'Not verified' ) . '</td></tr>';
    }
    push @b, '</tbody>', '</table>';

    for my $group ( [ 'By region', sub { defined $_[0]{region} ? $_[0]{region} : 'Region not given' } ],
                    [ 'By cycle',  sub { $_[0]{cycle} || 'weekday' } ] ) {
        my ( $heading, $key ) = @$group;
        my %by;
        push @{ $by{ $key->( $all->{$_} ) } }, $_ for @names;
        push @b, '<h2>' . h($heading) . '</h2>';
        for my $k ( sort keys %by ) {
            push @b, '<h3>' . h($k) . '</h3>', '<ul>';
            push @b, '<li><a href="traditions/' . h($_) . '.html">' . h( $all->{$_}{title} ) . '</a></li>' for @{ $by{$k} };
            push @b, '</ul>';
        }
    }
    return _frame( title => 'Date::DayOfWeek: weekday traditions', body => join( "\n", @b ), root => '' );
}

# --- the sources page ---

sub sources_page {
    my ($all) = @_;
    my %entry;    # grade => key => { source, uses => { name => note } }
    for my $name ( sort keys %$all ) {
        my $d = $all->{$name};
        my @lists = ( $d->{sources} || [] );
        push @lists, map { $_->{sources} || [] } map { $d->{variants}{$_} } sort keys %{ $d->{variants} || {} };
        for my $s ( map { @$_ } @lists ) {
            my $grade = defined $s->{grade} ? $s->{grade} : 'none';
            my $key = defined $s->{url} ? $s->{url} : $s->{citation};
            my $e = $entry{$grade}{$key} ||= { source => $s, uses => {} };
            $e->{uses}{$name} = 1;
        }
    }
    my @b;
    push @b, '<h1>Sources</h1>';
    push @b, '<p class="summary">Every source cited by any tradition, grouped by grade, so the weak ones are easy to find and replace.</p>';
    push @b, '<p>Grade A is a scholarly or period source that was read. Grade B is a secondary source that names its own sources. Grade C is a popular site, a pointer and not proof.</p>';
    for my $grade (qw( A B C none )) {
        my $keys = $entry{$grade} or next;
        push @b, '<h2>' . ( $grade eq 'none' ? 'Not graded' : "Grade $grade" ) . '</h2>', '<ul class="sources">';
        for my $key ( sort keys %$keys ) {
            my $e = $keys->{$key};
            my $s = $e->{source};
            my $head = defined $s->{url}
                ? '<a href="' . h( $s->{url} ) . '">' . h( defined $s->{citation} ? $s->{citation} : $s->{url} ) . '</a>'
                : h( $s->{citation} );
            my $uses = join ', ', map { '<a href="traditions/' . h($_) . '.html">' . h( $all->{$_}{title} ) . '</a>' } sort keys %{ $e->{uses} };
            push @b, '<li class="source">' . $head . '<br>Used by: ' . $uses . '.</li>';
        }
        push @b, '</ul>';
    }
    return _frame( title => 'Sources: Date::DayOfWeek traditions', body => join( "\n", @b ), root => '' );
}

# --- the engine page ---

sub engine_page {
    my @b;
    my $m = sub { '<a href="' . $METACPAN . $_[0] . '">' . h( $_[0] ) . '</a>' };
    push @b, '<h1>The engine</h1>';
    push @b, '<p class="summary">How a tradition becomes an answer.</p>';
    push @b, '<p>A tradition is a JSON data file, not a module. The module finds the files, checks them, and reads them for a date. This site is built from the same files.</p>';
    push @b, '<h2>Looking one up</h2>';
    push @b, '<p><code>lore()</code> gives what a tradition says about a date, as text. <code>lore_row()</code> gives the text and then the row\'s other fields. Both are in ' . $m->('Date::DayOfWeek::Lore') . ', and ' . $m->('Date::DayOfWeek') . ' exports them.</p>';
    push @b, '<pre><code>use Date::DayOfWeek qw( lore lore_row );
print lore( 18, 12, 2026, &#39;birthday&#39; ), &quot;\n&quot;;
my ( $text, %extra ) = lore_row( 18, 12, 2026, &#39;birthday&#39; );</code></pre>';
    push @b, '<h2>Listing them</h2>';
    push @b, '<p><code>traditions()</code> names every tradition, and can filter on its fields. <code>tradition_info()</code> gives one tradition\'s title, region, sources and text. <code>lore_values()</code> gives a tradition\'s rows. <code>cycles()</code> names the cycles a tradition can count in.</p>';
    push @b, '<h2>The date object</h2>';
    push @b, '<p><code>Date::DayOfWeek-&gt;new( 18, 12, 2026 )</code> holds a date. It answers <code>dayofweek</code>, <code>dayname</code>, <code>lore</code>, <code>lore_row</code>, <code>traditions</code> and <code>cycle</code>. See ' . $m->('Date::DayOfWeek') . '.</p>';
    push @b, '<h2>Cycles</h2>';
    push @b, '<p>The weekday is the usual cycle. Others, such as a five-day market week, have a length, position names and an anchor date. See ' . $m->('Date::DayOfWeek::Cycle') . '.</p>';
    push @b, '<h2>The command</h2>';
    push @b, '<pre><code>$ dayofweek --lore birthday 2026-12-18
Friday&#39;s child is loving and giving.
$ dayofweek --list</code></pre>';
    push @b, '<h2>Adding a tradition</h2>';
    push @b, '<p>A tradition is one data file and one test. It needs no Perl code. The authoring guide, ' . $m->('Date::DayOfWeek::Lore::Authoring') . ', says what goes in the file, how sources are graded, and the order to work in: tests first. Each tradition must have a summary, an about, examples that the tests run, and every source found, graded, with whether it was opened. ' . $m->('Date::DayOfWeek::DataFile') . ' finds the files on <code>@INC</code>.</p>';
    return _frame( title => 'The engine: Date::DayOfWeek', body => join( "\n", @b ), root => '' );
}

# --- everything ---

# All the pages, as path => content.
sub pages {
    my ($all) = @_;
    my %p = (
        'index.html'   => index_page($all),
        'sources.html' => sources_page($all),
        'engine.html'  => engine_page(),
        'style.css'    => _css(),
    );
    $p{"traditions/$_.html"} = tradition_page( $_, $all->{$_} ) for keys %$all;
    return \%p;
}

# Writes the site. Pages of traditions that are gone are removed.
sub write_site {
    my ( $pages, $out ) = @_;
    my $tdir = File::Spec->catdir( $out, 'traditions' );
    my @made = eval { make_path($tdir) };
    die "build-site: cannot make $tdir: " . ( $@ =~ /^mkdir \S+ ([^:]+: [^\n]*?) at / ? $1 : 'no such place' ) . "\n" if !-d $tdir;
    for my $path ( sort keys %$pages ) {
        my $file = File::Spec->catfile( $out, split m{/}, $path );
        my $ok = open my $fh, '>:utf8', $file;
        $ok &&= print {$fh} $pages->{$path};
        $ok &&= close $fh;    # uncoverable branch false
        die "build-site: cannot write $file: $!\n" unless $ok;
    }
    opendir my $dh, $tdir or die "build-site: cannot read $tdir: $!\n";  # uncoverable branch true
    for my $f ( readdir $dh ) {
        next unless $f =~ /\.html$/;
        unlink File::Spec->catfile( $tdir, $f ) unless exists $pages->{"traditions/$f"};
    }
    closedir $dh;
    return scalar keys %$pages;
}

1;
