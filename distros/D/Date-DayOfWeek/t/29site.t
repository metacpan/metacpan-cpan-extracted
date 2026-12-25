use strict;
use warnings;
use utf8;
use Test::More;
use File::Copy qw( copy );
use File::Find ();
use File::Path qw( make_path );
use File::Spec;
use File::Temp qw( tempdir );
use FindBin;
use JSON::PP ();
use Storable qw( dclone );

use Date::DayOfWeek::DataFile qw( read_data_file );

# Issue #65: the website, built from the data files by tools/build-site, so
# it never disagrees with the code. Plain HTML, one CSS file, no JavaScript.
# The generator reads <lib>/Date/DayOfWeek/Lore/*.json and writes pages.

my $script = File::Spec->catfile( $FindBin::Bin, '..', 'tools', 'build-site' );
my $ready  = -f $script;
my $lib    = File::Spec->catdir( $FindBin::Bin, '..', 'lib' );
my $shipped_dir = File::Spec->catdir( $lib, 'Date', 'DayOfWeek', 'Lore' );
my @shipped = sort map { m{([a-z0-9_]+)\.json$} ? $1 : () } glob( File::Spec->catfile( $shipped_dir, '*.json' ) );

sub slurp {
    my $f = shift;
    open my $fh, '<:utf8', $f or return '';
    local $/;
    return scalar <$fh>;
}

# Run the generator in a child perl: ( stdout, stderr, status ).
sub build {
    my @args = @_;
    my $dir  = tempdir( CLEANUP => 1 );
    my $efile = File::Spec->catfile( $dir, 'err.txt' );
    my $pid = open my $ph, '-|';
    die "fork: $!" unless defined $pid;
    if ( !$pid ) {
        open STDERR, '>', $efile or die $!;
        exec $^X, '-I' . $lib, $script, @args or die "exec: $!";
    }
    my $out = do { local $/; <$ph> };
    close $ph;
    my $status = $? >> 8;
    open my $in, '<', $efile or die $!;
    my $err = do { local $/; <$in> };
    return ( $out // '', $err // '', $status );
}

# Every file under a directory, relative, sorted.
sub tree {
    my $dir = shift;
    my @files;
    File::Find::find( { no_chdir => 1, wanted => sub { push @files, File::Spec->abs2rel( $File::Find::name, $dir ) if -f $File::Find::name } }, $dir );
    return sort @files;
}

# A small well-formedness check: balanced tags, quoted attributes, one
# doctype, one h1. Returns a list of problems.
my %VOID = map { $_ => 1 } qw( meta link br hr img input );
sub html_problems {
    my $html = shift;
    my @problems;
    push @problems, 'no doctype' unless $html =~ /\A<!DOCTYPE html>\n/;
    ( my $body = $html ) =~ s/<!--.*?-->//gs;
    my @stack;
    while ( $body =~ m{<(/?)([a-zA-Z][a-zA-Z0-9]*)((?:\s+[a-zA-Z-]+(?:="[^"]*")?)*)\s*(/?)>}g ) {
        my ( $close, $tag, $attrs, $self ) = ( $1, lc $2, $3, $4 );
        next if $VOID{$tag};
        if ($close) {
            my $open = pop @stack;
            push @problems, "unexpected </$tag>" . ( defined $open ? " (open: $open)" : '' ) unless defined $open && $open eq $tag;
        }
        else { push @stack, $tag }
    }
    push @problems, 'unclosed <' . join( '>, <', @stack ) . '>' if @stack;
    my $lt = () = $body =~ /<(?![\/!a-zA-Z])/g;
    push @problems, "$lt stray '<'" if $lt;
    my @h1 = $body =~ /<h1[ >]/g;
    push @problems, scalar(@h1) . ' h1 elements' unless @h1 == 1;
    push @problems, 'no lang' unless $html =~ /<html lang="en">/;
    push @problems, 'no charset' unless $html =~ /<meta charset="utf-8">/;
    push @problems, 'no title' unless $html =~ m{<title>[^<]+</title>};
    push @problems, 'a script element' if $html =~ /<script/i;
    push @problems, 'an event handler' if $html =~ /\son[a-z]+="/i;
    push @problems, 'a bare & (not an entity)' if $body =~ /&(?!(?:amp|lt|gt|quot|#\d+|#x[0-9a-f]+);)/i;
    return @problems;
}

# Local links that point at nothing.
sub broken_links {
    my ( $root, $page ) = @_;
    my $html = slurp( File::Spec->catfile( $root, $page ) );
    my @broken;
    my $dir = ( File::Spec->splitpath( File::Spec->catfile( $root, $page ) ) )[1];
    for my $href ( $html =~ /(?:href|src)="([^"]*)"/g ) {
        next if $href =~ m{^(?:https?:|mailto:|#)};
        ( my $path = $href ) =~ s/#.*//;
        next unless length $path;
        my $target = File::Spec->catfile( $dir, $path );
        push @broken, $href unless -e $target;
    }
    return @broken;
}

# The names of the test traditions that make an odd, small library.
my $docs_json = File::Spec->catfile( $FindBin::Bin, 'data', 'docs', 'lib', 'Date', 'DayOfWeek', 'Lore', 'test_documented.json' );

sub temp_lib {
    my @pairs = @_;    # name => data
    my $lib  = tempdir( CLEANUP => 1 );
    my $lore = File::Spec->catdir( $lib, 'Date', 'DayOfWeek', 'Lore' );
    make_path($lore);
    while (@pairs) {
        my ( $name, $data ) = splice @pairs, 0, 2;
        open my $fh, '>:utf8', File::Spec->catfile( $lore, "$name.json" ) or die $!;
        print {$fh} JSON::PP->new->canonical->pretty->encode($data);
        close $fh;
    }
    return $lib;
}

{

    # --- the command ---
    my $out_dir = tempdir( CLEANUP => 1 );
    my ( $out, $err, $status ) = build( '--lib', $lib, '--out', $out_dir );
    is( $status, 0, 'build-site on the shipped traditions: exit 0' ) or diag $err;
    like( $out, qr/wrote \d+ pages/, 'it says how many pages it wrote' );
    is( $err, '', 'and nothing on standard error' );

    my @files = tree($out_dir);
    my %have = map { $_ => 1 } @files;
    for my $f ( 'index.html', 'sources.html', 'engine.html', 'style.css' ) {
        ok( $have{$f}, "$f is built" );
    }
    for my $name (@shipped) {
        ok( $have{"traditions/$name.html"}, "a page for $name" );
    }
    is( scalar( grep {/\.html$/} @files ), 3 + @shipped, 'and no other pages' );
    ok( !grep( {/\.js$/} @files ), 'no JavaScript files' );

    # --- every page is well-formed, and its local links work ---
    for my $f ( grep {/\.html$/} @files ) {
        my @p = html_problems( slurp( File::Spec->catfile( $out_dir, $f ) ) );
        is_deeply( \@p, [], "$f is well-formed" );
        is_deeply( [ broken_links( $out_dir, $f ) ], [], "$f has no broken local links" );
    }
    my $css = $have{'style.css'} ? slurp( File::Spec->catfile( $out_dir, 'style.css' ) ) : '';
    like( $css, qr/prefers-color-scheme:\s*dark/, 'the CSS follows the reader\'s dark or light setting' );
    unlike( $css, qr/url\(\s*["']?https?:/, 'the CSS loads nothing from outside' );

    # --- the index ---
    my $index = $have{'index.html'} ? slurp( File::Spec->catfile( $out_dir, 'index.html' ) ) : '';
    like( $index, qr/<title>Date::DayOfWeek[^<]*<\/title>/, 'index: title' );
    like( $index, qr/cpanm Date::DayOfWeek/, 'index: how to install' );
    like( $index, qr/lore\(/, 'index: a short lore() example' );
    like( $index, qr{href="https://metacpan\.org/pod/Date::DayOfWeek"}, 'index: links to MetaCPAN' );
    like( $index, qr{href="https://github\.com/rbowen/date-dayofweek"}, 'index: links to GitHub' );
    like( $index, qr{href="sources\.html"}, 'index: links to the sources page' );
    like( $index, qr{href="engine\.html"}, 'index: links to the engine page' );
    like( $index, qr{<h2[^>]*>By region</h2>}, 'index: a list by region' );
    like( $index, qr{<h2[^>]*>By cycle</h2>}, 'index: a list by cycle' );
    for my $name (@shipped) {
        my $data = read_data_file( File::Spec->catfile( $shipped_dir, "$name.json" ) );
        like( $index, qr{href="traditions/\Q$name\E\.html"}, "index: links to $name" );
        my $title = $data->{title};
        $title =~ s/&/&amp;/g;
        $title =~ s/</&lt;/g;
        $title =~ s/>/&gt;/g;
        $title =~ s/"/&quot;/g;
        like( $index, qr/\Q$title\E/, "index: the title of $name" );
    }
    my @rows = $index =~ m{<tr[ >].*?</tr>}gs;
    ok( @rows >= @shipped, 'index: a table row for every tradition' );
    like( $index, qr/<th scope="col">Region<\/th>/, 'index: table headings are marked up' );
    like( $index, qr/Verified|Not verified/, 'index: says whether the wording is verified' );

    # --- a page for each tradition ---
    for my $name (@shipped) {
        my $page = slurp( File::Spec->catfile( $out_dir, 'traditions', "$name.html" ) );
        my $data = read_data_file( File::Spec->catfile( $shipped_dir, "$name.json" ) );
        my $esc = sub { my $s = shift; $s =~ s/&/&amp;/g; $s =~ s/</&lt;/g; $s =~ s/>/&gt;/g; $s =~ s/"/&quot;/g; $s };
        like( $page, qr{<h1>\Q@{[ $esc->( $data->{title} ) ]}\E</h1>}, "$name: the title is the h1" );
        like( $page, qr/\Q@{[ $esc->( $data->{summary} ) ]}\E/, "$name: the summary" );
        for my $para ( split /\n\s*\n/, $data->{about} ) {
            ( my $flat = $para ) =~ s/\s+/ /g;
            like( $page, qr{<p>\Q@{[ $esc->($flat) ]}\E</p>}, "$name: an about paragraph" ) or last;
        }
        like( $page, qr{<pre>}, "$name: the text in a pre block" ) if defined $data->{full_text};
        for my $line ( split /\n/, $data->{full_text} || '' ) {
            like( $page, qr/\Q@{[ $esc->($line) ]}\E/, "$name: a line of the text" ) or last;
        }
        for my $pos ( sort keys %{ $data->{rows} } ) {
            like( $page, qr{<th scope="row">\Q$pos\E</th>}, "$name: a table row for $pos" );
        }
        like( $page, qr{<th scope="col">Day</th>}, "$name: the days table has headings" );

        # every source, reliable or not
        for my $s ( @{ $data->{sources} } ) {
            if ( defined $s->{url} ) {
                like( $page, qr{<a href="\Q@{[ $esc->( $s->{url} ) ]}\E"}, "$name: links to $s->{url}" );
            }
            else {
                like( $page, qr/\Q@{[ $esc->( $s->{citation} ) ]}\E/, "$name: cites a book" );
            }
            like( $page, qr/Grade \Q$s->{grade}\E/, "$name: a source's grade" ) if defined $s->{grade};
            like( $page, qr/\Q@{[ $esc->( $s->{note} ) ]}\E/, "$name: a source's note" ) if defined $s->{note};
        }
        my $opened     = grep { $_->{opened} } @{ $data->{sources} };
        my $not_opened = grep { !$_->{opened} } @{ $data->{sources} };
        like( $page, qr/Opened/,     "$name: says a source was opened" ) if $opened;
        like( $page, qr/Not opened/, "$name: says a source was not opened" ) if $not_opened;
        like( $page, $data->{verified} ? qr/The wording is verified/ : qr/The wording is not verified/, "$name: says whether the wording is verified" );

        # examples, as Perl and as a command, with the answer
        for my $e ( @{ $data->{examples} } ) {
            my ( $y, $m, $d ) = split /-/, $e->{date};
            my $text = $esc->( $e->{text} );
            like( $page, qr/lore\( \Q@{[ $d + 0 ]}\E, \Q@{[ $m + 0 ]}\E, \Q$y\E, '\Q$name\E'/, "$name: the Perl for the example on $e->{date}" );
            like( $page, qr/dayofweek --lore \Q$name\E[^<\n]*\Q$e->{date}\E/, "$name: the command for the example on $e->{date}" );
            like( $page, qr/\Q$text\E/, "$name: the answer for the example on $e->{date}" );
        }

        # the links out
        like( $page, qr{href="https://metacpan\.org/pod/Date::DayOfWeek::Lore::[A-Za-z]+"}, "$name: links to the POD page on MetaCPAN" );
        like( $page, qr{href="https://github\.com/rbowen/date-dayofweek/blob/main/lib/Date/DayOfWeek/Lore/\Q$name\E\.json"}, "$name: links to the data file on GitHub" );
        like( $page, qr{href="https://github\.com/rbowen/date-dayofweek/issues\?q=}, "$name: links to the issues" );
        like( $page, qr{href="\.\./index\.html"}, "$name: links back to the index" );
        like( $page, qr{href="\.\./style\.css"}, "$name: uses the style sheet" );
    }

    # --- the sources page ---
    my $src = $have{'sources.html'} ? slurp( File::Spec->catfile( $out_dir, 'sources.html' ) ) : '';
    like( $src, qr{<h2[^>]*>Grade A</h2>}, 'sources: grade A' );
    like( $src, qr{<h2[^>]*>Grade B</h2>}, 'sources: grade B' );
    like( $src, qr{<h2[^>]*>Grade C</h2>}, 'sources: grade C, the weak ones, are listed too' );
    my %urls;
    for my $name (@shipped) {
        my $data = read_data_file( File::Spec->catfile( $shipped_dir, "$name.json" ) );
        $urls{ $_->{url} }{$name} = 1 for grep { defined $_->{url} } @{ $data->{sources} };
        for my $v ( values %{ $data->{variants} || {} } ) {
            $urls{ $_->{url} }{$name} = 1 for grep { defined $_->{url} } @{ $v->{sources} || [] };
        }
    }
    my $missing = grep { $src !~ /\Q$_\E/ } map { my $u = $_; $u =~ s/&/&amp;/g; $u } keys %urls;
    is( $missing, 0, 'sources: every URL from every tradition (and variant) is on the page' );
    like( $src, qr{href="traditions/birthday\.html"}, 'sources: links back to the traditions that use a source' );

    # --- the engine page ---
    my $eng = $have{'engine.html'} ? slurp( File::Spec->catfile( $out_dir, 'engine.html' ) ) : '';
    for my $what ( 'lore', 'lore_row', 'traditions', 'tradition_info', 'lore_values', 'cycles', 'dayofweek', 'Date::DayOfWeek::Lore::Authoring' ) {
        like( $eng, qr/\Q$what\E/, "engine: mentions $what" );
    }
    like( $eng, qr{href="https://metacpan\.org/pod/Date::DayOfWeek::Lore"}, 'engine: links to Date::DayOfWeek::Lore on MetaCPAN' );
    like( $eng, qr{href="https://metacpan\.org/pod/Date::DayOfWeek::Lore::Authoring"}, 'engine: links to the authoring guide' );
    like( $eng, qr{href="https://metacpan\.org/pod/Date::DayOfWeek::Cycle"}, 'engine: links to the cycles' );

    # --- the same data gives the same site ---
    my $again = tempdir( CLEANUP => 1 );
    build( '--lib', $lib, '--out', $again );
    my $same = 1;
    for my $f (@files) {
        $same = 0 unless -f File::Spec->catfile( $again, $f ) && slurp( File::Spec->catfile( $again, $f ) ) eq slurp( File::Spec->catfile( $out_dir, $f ) );
    }
    ok( $same, 'building twice gives the same files' );
    is_deeply( [ tree($again) ], \@files, 'and the same list of files' );

    # --- a rebuild removes the page of a tradition that is gone ---
    my $d1 = dclone( read_data_file($docs_json) );
    my $d2 = dclone($d1);
    $d2->{name} = 'test_second';
    $d2->{title} = 'The second test tradition';
    my $small = temp_lib( test_documented => $d1, test_second => $d2 );
    my $site = tempdir( CLEANUP => 1 );
    ( $out, $err, $status ) = build( '--lib', $small, '--out', $site );
    is( $status, 0, 'a small library builds' ) or diag $err;
    ok( -f File::Spec->catfile( $site, 'traditions', 'test_second.html' ), 'two pages' );
    unlink File::Spec->catfile( $small, 'Date', 'DayOfWeek', 'Lore', 'test_second.json' );
    ( $out, $err, $status ) = build( '--lib', $small, '--out', $site );
    ok( !-e File::Spec->catfile( $site, 'traditions', 'test_second.html' ), 'a rebuild removes the page of a tradition that is gone' );
    ok( -f File::Spec->catfile( $site, 'traditions', 'test_documented.html' ), 'and keeps the others' );

    # --- awkward text is escaped ---
    my $odd = dclone( read_data_file($docs_json) );
    $odd->{title}   = 'Odd <script>alert(1)</script> & "quotes"';
    $odd->{summary} = 'A <b>summary</b> with & and "quotes".';
    $odd->{about}   = "An <i>about</i> paragraph & more.\n\nA second one with <a href=\"x\">a tag</a>.";
    $odd->{rows}{monday} = 'Monday <b>';
    $odd->{examples}[0]{text} = 'Monday <b>';
    $odd->{sources}[0]{url} = 'https://example.com/a?x=1&y=2';
    $odd->{sources}[1]{note} = 'A note with <tags> & "quotes".';
    my $odd_lib = temp_lib( test_documented => $odd );
    my $odd_site = tempdir( CLEANUP => 1 );
    ( $out, $err, $status ) = build( '--lib', $odd_lib, '--out', $odd_site );
    is( $status, 0, 'awkward text builds' ) or diag $err;
    my $odd_page = -f File::Spec->catfile( $odd_site, 'traditions', 'test_documented.html' )
        ? slurp( File::Spec->catfile( $odd_site, 'traditions', 'test_documented.html' ) ) : '';
    unlike( $odd_page, qr/<script/i, 'awkward text: no script element' );
    like( $odd_page, qr/Odd &lt;script&gt;alert\(1\)&lt;\/script&gt; &amp; &quot;quotes&quot;/, 'awkward text: the title is escaped' );
    like( $odd_page, qr/A &lt;b&gt;summary&lt;\/b&gt; with &amp; and &quot;quotes&quot;\./, 'awkward text: the summary is escaped' );
    like( $odd_page, qr{href="https://example\.com/a\?x=1&amp;y=2"}, 'awkward text: an & in a URL is escaped' );
    is_deeply( [ html_problems($odd_page) ], [], 'awkward text: the page is well-formed' );
    for my $f ( 'index.html', 'sources.html' ) {
        my $p = -f File::Spec->catfile( $odd_site, $f ) ? slurp( File::Spec->catfile( $odd_site, $f ) ) : '';
        is_deeply( [ html_problems($p) ], [], "awkward text: $f is well-formed" );
        unlike( $p, qr/<script/i, "awkward text: $f has no script element" );
    }

    # --- every test tradition builds (options, splits, conditions, other cycles, variants) ---
    my %test_lore;
    for my $d ( map { File::Spec->catdir( $FindBin::Bin, 'data', $_, 'lib', 'Date', 'DayOfWeek', 'Lore' ) } qw( lib lore54 lore55 docs ) ) {
        for my $file ( glob( File::Spec->catfile( $d, 'test_*.json' ) ) ) {
            my ($n) = $file =~ m{([a-z0-9_]+)\.json$};
            next if $n =~ /broken|misnamed/;
            my $data = eval { read_data_file($file) } or next;
            $test_lore{$n} //= $data;
        }
    }
    my $all_lib  = temp_lib(%test_lore);
    # test_market counts in a test-only cycle, which the library brings along
    my $cycle_dir = File::Spec->catdir( $all_lib, 'Date', 'DayOfWeek', 'Cycle' );
    make_path($cycle_dir);
    copy( $_, $cycle_dir ) for glob( File::Spec->catfile( $FindBin::Bin, 'data', 'lore54', 'lib', 'Date', 'DayOfWeek', 'Cycle', '*.json' ) );
    my $all_site = tempdir( CLEANUP => 1 );
    ( $out, $err, $status ) = build( '--lib', $all_lib, '--out', $all_site );
    is( $status, 0, 'every test tradition builds' ) or diag $err;
    for my $n ( sort keys %test_lore ) {
        my $page = File::Spec->catfile( $all_site, 'traditions', "$n.html" );
        ok( -f $page, "a page for $n" ) or next;
        is_deeply( [ html_problems( slurp($page) ) ], [], "$n: well-formed" );
        is_deeply( [ broken_links( $all_site, "traditions/$n.html" ) ], [], "$n: no broken local links" );
    }

    # --- a tradition with no about and no examples still gets a page ---
    my $bare = { name => 'bare', title => 'Bare', rows => { monday => 'Mon' }, sources => [ { citation => 'A book' } ] };
    my $bare_lib = temp_lib( bare => $bare );
    my $bare_site = tempdir( CLEANUP => 1 );
    ( $out, $err, $status ) = build( '--lib', $bare_lib, '--out', $bare_site );
    is( $status, 0, 'a bare tradition builds' ) or diag $err;
    my $bare_page = File::Spec->catfile( $bare_site, 'traditions', 'bare.html' );
    ok( -f $bare_page, 'and has a page' );
    is_deeply( [ -f $bare_page ? html_problems( slurp($bare_page) ) : ('no page') ], [], 'which is well-formed' );

    # --- usage ---
    ( $out, $err, $status ) = build('--nonsense');
    is( $status, 2, 'an unknown option: exit 2' );
    ( $out, $err, $status ) = build( '--lib', File::Spec->catdir( $small, 'nowhere' ), '--out', $site );
    is( $status, 2, 'a --lib that is not a directory: exit 2' );
    like( $err, qr/nowhere/, 'and the message names it' );
    ( $out, $err, $status ) = build('--help');
    is( $status, 0, '--help: exit 0' );
    like( $out . $err, qr/build-site/, 'and names the tool' );

    # a broken data file stops the run and writes nothing
    my $broken_lib = temp_lib( test_documented => dclone( read_data_file($docs_json) ) );
    open my $bad, '>', File::Spec->catfile( $broken_lib, 'Date', 'DayOfWeek', 'Lore', 'broken.json' ) or die $!;
    print {$bad} '{ not json';
    close $bad;
    my $broken_site = tempdir( CLEANUP => 1 );
    ( $out, $err, $status ) = build( '--lib', $broken_lib, '--out', $broken_site );
    is( $status, 2, 'a broken data file: exit 2' );
    like( $err, qr/broken\.json/, 'and the message names the file' );
    is_deeply( [ tree($broken_site) ], [], 'and nothing is written' );
}

# --- the site is not in the CPAN tarball ---
{
    open my $mf, '<', File::Spec->catfile( $FindBin::Bin, '..', 'MANIFEST' ) or die $!;
    my @site = grep { m{^site/} } map { /^(\S+)/ ? $1 : () } <$mf>;
    close $mf;
    is_deeply( \@site, [], 'site/ is not in MANIFEST' );
    my $ignore = File::Spec->catfile( $FindBin::Bin, '..', '.gitignore' );
    my $text = -f $ignore ? slurp($ignore) : '';
  {
      SKIP: {
            skip 'there is no .gitignore in the CPAN tarball', 1 unless -f $ignore;
            like( $text, qr{^/?site/?$}m, 'site/ is in .gitignore, so it is never committed' );
        }
    }
}

# --- the author test for outside links is in xt/, not in make test ---
{
    my $xt = File::Spec->catfile( $FindBin::Bin, '..', 'xt', 'site-links.t' );
  {
        ok( -f $xt, 'xt/site-links.t exists' );
        my $text = -f $xt ? slurp($xt) : '';
        like( $text, qr/AUTHOR_TESTING|RELEASE_TESTING/, 'it runs only for the author' );
        like( $text, qr/skip_all/, 'and skips otherwise' );
        open my $mf, '<', File::Spec->catfile( $FindBin::Bin, '..', 'MANIFEST' ) or die $!;
        my @in = grep { m{^xt/} } map { /^(\S+)/ ? $1 : () } <$mf>;
        close $mf;
        is_deeply( \@in, ['xt/site-links.t'], 'and is in MANIFEST' ) if -f $xt;
    }
}

# --- the site builder, odd shapes and failures ---
SKIP: {
    skip 'tools/build-site is not written', 1 unless $ready;

    # a data file that is JSON but not a tradition
    my $lib_bad = tempdir( CLEANUP => 1 );
    my $lore = File::Spec->catdir( $lib_bad, 'Date', 'DayOfWeek', 'Lore' );
    make_path($lore);
    open my $fh, '>', File::Spec->catfile( $lore, 'notatradition.json' ) or die $!;
    print {$fh} '{"name": "notatradition"}';
    close $fh;
    my $site = tempdir( CLEANUP => 1 );
    my ( $out, $err, $status ) = build( '--lib', $lib_bad, '--out', $site );
    is( $status, 2, 'a file that is JSON but not a tradition: exit 2' );
    like( $err, qr/notatradition\.json: missing 'rows'/, 'and the message says what is wrong' );
    is_deeply( [ tree($site) ], [], 'and nothing is written' );

    # --out that is a file, not a directory
    my $file_out = File::Spec->catfile( $site, 'afile' );
    open my $af, '>', $file_out or die $!;
    close $af;
    my $one = temp_lib( bare => { name => 'bare', title => 'Bare', rows => { monday => 'Mon' }, sources => [ { citation => 'A book' } ] } );
    ( $out, $err, $status ) = build( '--lib', $one, '--out', $file_out );
    is( $status, 2, '--out that is a file: exit 2' );
        like( $err, qr/^build-site: cannot make .*afile/, 'and the message comes from build-site and names the path' );


  SKIP: {
        skip 'cannot make a directory unwritable as root', 2 if $> == 0;
        my $ro = tempdir( CLEANUP => 1 );
        chmod 0555, $ro;
        ( $out, $err, $status ) = build( '--lib', $one, '--out', File::Spec->catdir( $ro, 'site' ) );
        chmod 0755, $ro;
        is( $status, 2, '--out in a directory that cannot be written: exit 2' );
                    like( $err, qr/^build-site: cannot make .*site/, 'and the message comes from build-site and names the path' );

    }

    # every optional part missing from a variant; sources with every shape
    my $odd = {
        name => 'odd_shapes', title => 'Odd shapes', rows => { monday => ['Two,', 'lines.'], tuesday => { text => 'T', meaning => 'M' } },
        verified => JSON::PP::true(),
        conditions => [ { weekday => 'friday', day => 13, text => 'Friday the 13th' }, { weekday => 'friday', nth => -1, text => 'Last Friday' },
                        { weekday => 'friday', month => 6, text => 'A June Friday' } ],
        splits => { wednesday => { hour => 18, before => 'wednesday_day', after => 'wednesday_night' } },
        options => { sex => [ 'm', 'f' ] },
        sources => [
            { url => 'https://example.com/a', citation => 'Named link', grade => 'A', opened => 1, note => 'One.' },
            { citation => 'A book, no grade' },
        ],
        variants => {
            bare    => { rows => { monday => 'Other' } },
            sourced => { title => 'Sourced', summary => 'S.', rows => { monday => 'Third' }, full_text => "Line one\nLine two", notes => 'Note.',
                         verified => 0, sources => [ { url => 'https://example.com/v', grade => 'B', opened => 0, note => 'V.' } ] },
            checked => { rows => { monday => 'Fourth' }, verified => 1 },
        },
    };
    $odd->{rows}{wednesday_day}   = 'Day';
    $odd->{rows}{wednesday_night} = 'Night';
    $odd->{rows}{friday}          = { m => 'Kofi', f => 'Afua' };
    my $odd_lib  = temp_lib( odd_shapes => $odd );
    my $odd_site = tempdir( CLEANUP => 1 );
    ( $out, $err, $status ) = build( '--lib', $odd_lib, '--out', $odd_site );
    is( $status, 0, 'a tradition with odd shapes builds' ) or diag $err;
    my $page = slurp( File::Spec->catfile( $odd_site, 'traditions', 'odd_shapes.html' ) );
    is_deeply( [ html_problems($page) ], [], 'and is well-formed' );
    like( $page, qr/The bare variant/, 'a variant with no title is named by its key' );
    like( $page, qr/Line one\nLine two/, 'a variant\'s full text is shown' );
    like( $page, qr/the 13th/, 'a condition on a day of the month' );
    like( $page, qr/number -1 in the month/, 'a condition on the last weekday of the month' );
    like( $page, qr/month 6/, 'a condition on a month' );
    like( $page, qr/before 18:00 it is wednesday_day/, 'a split day' );
    like( $page, qr/sex: m, f/, 'an option' );
    like( $page, qr/m: Kofi/, 'a row keyed by an option value' );
    like( $page, qr/The wording of this variant is verified/, 'a variant that is verified' );
    like( $page, qr/The wording of this variant is not verified/, 'a variant that is not verified' );
    like( $page, qr/A book, no grade/, 'a source with only a citation' );
    like( $page, qr{<a href="https://example\.com/a">Named link</a>}, 'a source with a url and a citation is linked with its name' );
    my $sources = slurp( File::Spec->catfile( $odd_site, 'sources.html' ) );
    like( $sources, qr/Not graded/, 'the sources page has a heading for sources with no grade' );
    like( $sources, qr/https:\/\/example\.com\/v/, 'and lists a variant\'s source' );
    like( $sources, qr/A book, no grade/, 'and a citation with no url' );
}

done_testing();
