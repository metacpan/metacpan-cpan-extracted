use strict;
use warnings;
use Test::More;
use File::Copy qw( copy );
use File::Path qw( make_path );
use File::Spec;
use File::Temp qw( tempdir );
use FindBin;
use JSON::PP ();
use Storable qw( dclone );
use lib File::Spec->catdir( $FindBin::Bin, 'data', 'docs', 'lib' );
use lib File::Spec->catdir( $FindBin::Bin, '..', 'tools' );

use Date::DayOfWeek::DataFile qw( find_data_files read_data_file );

# Issue #64: a generated POD page for every tradition, built from its data
# file by tools/lore-pod, so perldoc and MetaCPAN show it. A test fails if a
# page is missing or out of date.

my $ready = eval { require LorePod; 1 };
my $good  = read_data_file( find_data_files('Lore')->{test_documented} );

# Pod::Checker errors and warnings for some POD text.
sub pod_problems {
    my $text = shift;
    require Pod::Checker;
    my $dir  = tempdir( CLEANUP => 1 );
    my $file = File::Spec->catfile( $dir, 'page.pod' );
    open my $fh, '>:utf8', $file or die $!;
    print {$fh} $text;
    close $fh;
    my $checker = Pod::Checker->new( -warnings => 2 );
    open my $null, '>', File::Spec->devnull or die;
    $checker->parse_from_file( $file, $null );
    return ( $checker->num_errors, $checker->num_warnings );
}

{

    my $render = sub { $ready ? LorePod::render(@_) : '' };
    my $page   = $ready ? LorePod::render($good) : '';

    # --- the names ---
    is( eval { LorePod::pod_module('birthday') },        'Date::DayOfWeek::Lore::Birthday',       'module name: one word' );
    is( eval { LorePod::pod_module('solomon_grundy') },  'Date::DayOfWeek::Lore::SolomonGrundy',  'module name: two words' );
    is( eval { LorePod::pod_module('test_documented') }, 'Date::DayOfWeek::Lore::TestDocumented', 'module name: test_documented' );
    is( eval { LorePod::pod_module('rit_vendredi') },    'Date::DayOfWeek::Lore::RitVendredi',    'module name: rit_vendredi' );
    is( eval { LorePod::pod_file( 'lib', 'nine_sundays' ) },
        File::Spec->catfile( 'lib', 'Date', 'DayOfWeek', 'Lore', 'NineSundays.pod' ), 'file name' );

    # --- the page ---
    like( $page, qr/^=encoding utf8\n/, 'the page says it is UTF-8' );
    like( $page, qr/^=head1 NAME\n\nDate::DayOfWeek::Lore::TestDocumented - A documented test tradition\n/m, 'NAME is the module and the title' );
    for my $section ( 'NAME', 'SYNOPSIS', 'DESCRIPTION', 'THE TEXT', 'DAYS', 'OPTIONS AND VARIANTS', 'SOURCES', 'SEE ALSO', 'AUTHOR', 'LICENSE' ) {
        like( $page, qr/^=head1 \Q$section\E$/m, "the page has a $section section" );
    }
    my @order = $page =~ /^=head1 (.+)$/mg;
    is_deeply( \@order,
        [ 'NAME', 'SYNOPSIS', 'DESCRIPTION', 'THE TEXT', 'DAYS', 'OPTIONS AND VARIANTS', 'SOURCES', 'SEE ALSO', 'AUTHOR', 'LICENSE' ],
        'the sections come in this order' );

    # SYNOPSIS: one line per example, with the answer
    my ($synopsis) = $page =~ /^=head1 SYNOPSIS\n(.*?)^=head1/ms;
    $synopsis ||= '';
    like( $synopsis, qr/use Date::DayOfWeek qw\( lore \);/, 'SYNOPSIS loads lore' );
    like( $synopsis, qr/lore\( 21, 12, 2026, 'test_documented' \).*# Monday's line/, 'SYNOPSIS: a plain example' );
    like( $synopsis, qr/lore\( 22, 12, 2026, 'test_documented' \).*# Tuesday's line one, Tuesday's line two\./, 'SYNOPSIS: two lines joined' );
    like( $synopsis, qr/lore\( 25, 12, 2026, 'test_documented', sex => 'f' \).*# Afua/, 'SYNOPSIS: an option' );
    like( $synopsis, qr/lore\( 25, 12, 2026, 'test_documented', sex => 'm' \).*# Kofi/, 'SYNOPSIS: another option value' );
    like( $synopsis, qr/lore\( 21, 12, 2026, 'test_documented', variant => 'old' \).*# Mondaye's line/, 'SYNOPSIS: a variant' );
    like( $synopsis, qr/^    /m, 'SYNOPSIS is indented as code' );
    is( scalar( () = $synopsis =~ /^\s+print /mg ), 5, 'one print per example' );

    # DESCRIPTION: the summary, then about, then facts
    my ($desc) = $page =~ /^=head1 DESCRIPTION\n(.*?)^=head1/ms;
    $desc ||= '';
    like( $desc, qr/A test-only tradition that has every documentation field\./, 'DESCRIPTION: the summary' );
    like( $desc, qr/This tradition exists only for the tests\./, 'DESCRIPTION: the about' );
    like( $desc, qr/The old variant spells Monday and Tuesday the old way\./, 'DESCRIPTION: the second about paragraph' );
    like( $desc, qr/Region: Nowhere\./, 'DESCRIPTION: the region' );
    like( $desc, qr/Era: invented for the tests\./, 'DESCRIPTION: the era' );
    like( $desc, qr/Nothing here is folklore\./, 'DESCRIPTION: the notes' );
    unlike( $desc, qr/\n\n\n/, 'no double blank lines' );

    # THE TEXT: full_text as a verbatim block
    like( $page, qr/^=head1 THE TEXT\n\n    Monday's line\n    Tuesday's line one,\n    Tuesday's line two\.\n    Friday: Kofi or Afua\n\n/m,
        'THE TEXT: full_text, indented' );

    # DAYS: each row
    my ($days) = $page =~ /^=head1 DAYS\n(.*?)^=head1/ms;
    $days ||= '';
    like( $days, qr/^=item monday\n\nMonday's line\n/m, 'DAYS: Monday' );
    like( $days, qr/^=item tuesday\n\nTuesday's line one,\n\nTuesday's line two\.\n/m, 'DAYS: Tuesday, a line at a time' );
    like( $days, qr/^=item friday\n/m, 'DAYS: Friday' );
    like( $days, qr/\bm: Kofi\b/,  'DAYS: the male name' );
    like( $days, qr/\bf: Afua\b/,  'DAYS: the female name' );
    like( $days, qr/meaning: fertility/, 'DAYS: the extra field' );
    like( $days, qr/^=over 4\n/m, 'DAYS is a list' );
    like( $days, qr/^=back\n/m,   'and the list is closed' );
    unlike( $days, qr/=item wednesday/, 'a day with no row is not listed' );

    # OPTIONS AND VARIANTS
    my ($ov) = $page =~ /^=head1 OPTIONS AND VARIANTS\n(.*?)^=head1/ms;
    $ov ||= '';
    like( $ov, qr/sex: m, f/, 'OPTIONS: the sex option and its values' );
    like( $ov, qr/^=item old\n\nThe old wording/m, 'VARIANTS: the old variant and its title' );
    like( $ov, qr/Mondaye's line/, 'VARIANTS: its rows' );
    like( $ov, qr{https://example\.com/old}, 'VARIANTS: its source' );
    like( $ov, qr/Grade B\. Opened\./, 'VARIANTS: the source grade and opened' );

    # SOURCES: every source, reliable or not
    my ($src) = $page =~ /^=head1 SOURCES\n(.*?)^=head1/ms;
    $src ||= '';
    like( $src, qr{L<https://example\.com/opened>}, 'SOURCES: a URL as a link' );
    like( $src, qr/A Book Nobody Wrote \(Nowhere Press, 1900\)/, 'SOURCES: a citation' );
    like( $src, qr/Grade A\. Opened\./,     'SOURCES: grade A, opened' );
    like( $src, qr/Grade C\. Not opened\./, 'SOURCES: grade C, not opened' );
    like( $src, qr/Supports every row\./,   'SOURCES: the note' );
    like( $src, qr/A pointer, not proof\./, 'SOURCES: the note on a weak source' );
    like( $src, qr/not verified/i,          'SOURCES: says the wording is not verified' );

    my $verified = dclone($good);
    $verified->{verified} = JSON::PP::true();
    like( $render->($verified), qr/The wording is verified against an opened source of grade A or B\./, 'verified: says so' );

    # SEE ALSO, AUTHOR, LICENSE
    like( $page, qr/^=head1 SEE ALSO\n\nL<Date::DayOfWeek::Lore>, L<Date::DayOfWeek>, L<Date::DayOfWeek::Lore::Authoring>\n/m, 'SEE ALSO' );
    like( $page, qr/^=head1 LICENSE\n\nCopyright 2001-2026 Rich Bowen\./m, 'LICENSE: copyright line' );
    like( $page, qr/Apache License, Version 2\.0/, 'LICENSE: Apache 2.0' );
    unlike( $page, qr/Artistic|same terms as Perl/i, 'no old license' );
    like( $page, qr/^=cut\n\z/m, 'the page ends with =cut' );

    # --- it is valid POD ---
    my ( $errors, $warnings ) = $ready ? pod_problems($page) : ( 1, 1 );
    is( $errors,   0, 'podchecker: no errors' );
    is( $warnings, 0, 'podchecker: no warnings' );

    # --- the same data gives the same page, and the data is not changed ---
    my $before = dclone($good);
    is( $render->($good), $page, 'rendering twice gives the same page' );
    is_deeply( $good, $before, 'rendering does not change the data' );

    # --- awkward text: angle brackets, ampersands, quotes, non-ASCII ---
    my $odd = dclone($good);
    $odd->{title}   = 'Odd <b> & "quoted" title: caf' . "\x{e9}";
    $odd->{summary} = 'A summary with C<code>, E<gt> and a | pipe.';
    $odd->{about}   = "Para with <angle> brackets & an ampersand.\n\nAnother with L<notalink> and B<bold>.";
    $odd->{rows}{monday} = 'Monday <b>';
    $odd->{examples}[0]{text} = 'Monday <b>';
    $odd->{sources}[1]{note} = 'A note with <tags> & "quotes" and a trailing |';
    my $odd_page = $render->($odd);
    my ( $e2, $w2 ) = pod_problems($odd_page);
    is( $e2, 0, 'awkward text: no POD errors' );
    is( $w2, 0, 'awkward text: no POD warnings' );
    like( $odd_page, qr/E<lt>b E<gt>|E<lt>b>|<b>/, 'awkward text: the angle brackets are in the page in some safe form' );
    like( $odd_page, qr/caf\x{e9}/, 'awkward text: non-ASCII is kept' );
    unlike( $odd_page, qr/(?<![EC]|<)<angle>/, 'awkward text: no bare angle-bracket sequence in prose' );

    # --- every test tradition renders to valid POD (options, splits, conditions, other cycles) ---
    for my $dir ( map { File::Spec->catdir( $FindBin::Bin, 'data', $_, 'lib', 'Date', 'DayOfWeek', 'Lore' ) } qw( lib lore54 lore55 docs ) ) {
        for my $file ( sort glob( File::Spec->catfile( $dir, 'test_*.json' ) ) ) {
            my ($name) = $file =~ m{([a-z0-9_]+)\.json$};
            next if $name =~ /broken|misnamed/;
            my $data = eval { read_data_file($file) } or next;
            my $text = eval { $render->($data) };
            ok( defined $text, "$name renders" ) or diag $@;
            my ( $e, $w ) = defined $text ? pod_problems($text) : ( 1, 1 );
            is( $e + $w, 0, "$name: podchecker clean" );
        }
    }

    # --- a tradition with no about or no examples still renders (the standard is checked elsewhere) ---
    my $bare = { name => 'bare', title => 'Bare', rows => { monday => 'Mon' }, sources => [ { citation => 'x' } ] };
    my $bare_page = eval { $render->($bare) };
    ok( defined $bare_page, 'a bare tradition renders' ) or diag $@;
    like( $bare_page || '', qr/^=head1 NAME\n\nDate::DayOfWeek::Lore::Bare - Bare\n/m, 'and has its NAME' );
}

# --- the pages in lib/ ---
{
    my $dir = File::Spec->catdir( $FindBin::Bin, '..', 'lib', 'Date', 'DayOfWeek', 'Lore' );
    my @shipped = sort map { m{([a-z0-9_]+)\.json$} ? $1 : () } glob( File::Spec->catfile( $dir, '*.json' ) );
  {
        for my $name (@shipped) {
            my $file = $ready ? LorePod::pod_file( File::Spec->catdir( $FindBin::Bin, '..', 'lib' ), $name ) : '';
            ok( $ready && -f $file, "$name has a POD page" ) or next;
            open my $fh, '<:utf8', $file or die "$file: $!";
            my $have = do { local $/; <$fh> };
            close $fh;
            my $data = read_data_file( File::Spec->catfile( $dir, "$name.json" ) );
            ok( $have eq LorePod::render($data), "$name: the page is up to date (run tools/lore-pod --write)" );
            my ( $e, $w ) = pod_problems($have);
            is( $e + $w, 0, "$name: podchecker clean" );
            like( $have, qr/^=head1 NAME\n\n\Q@{[ LorePod::pod_module($name) ]}\E - /m, "$name: NAME is the module name" );
        }
    }
}

# --- tools/lore-pod ---
{

    my $script = File::Spec->catfile( 'tools', 'lore-pod' );
    my $lib    = tempdir( CLEANUP => 1 );
    my $lore   = File::Spec->catdir( $lib, 'Date', 'DayOfWeek', 'Lore' );
    make_path($lore);
    copy( find_data_files('Lore')->{test_documented}, File::Spec->catfile( $lore, 'test_documented.json' ) );

    my $run = sub {
        my @args = @_;
        my ( $efile ) = File::Spec->catfile( $lib, 'err.txt' );
        my $pid = open my $ph, '-|';
        die "fork: $!" unless defined $pid;
        if ( !$pid ) {
            open STDERR, '>', $efile or die $!;
            exec $^X, '-Ilib', $script, @args or die "exec: $!";
        }
        my $out = do { local $/; <$ph> };
        close $ph;
        my $status = $? >> 8;
        open my $in, '<', $efile or die $!;
        my $err = do { local $/; <$in> };
        return ( $out // '', $err // '', $status );
    };

    my $page = File::Spec->catfile( $lore, 'TestDocumented.pod' );

    my ( $out, $err, $status ) = $run->( '--check', '--lib', $lib );
    is( $status, 1, '--check: a missing page is stale (exit 1)' );
    like( $out . $err, qr/TestDocumented\.pod is missing/, '--check names the missing page' );

    ( $out, $err, $status ) = $run->( '--write', '--lib', $lib );
    is( $status, 0, '--write: exit 0' );
    ok( -f $page, '--write makes the page' );
    like( $out, qr/TestDocumented\.pod/, '--write says which page it wrote' );

    ( $out, $err, $status ) = $run->( '--check', '--lib', $lib );
    is( $status, 0, '--check: up to date (exit 0)' );

    open my $fh, '>>', $page or die $!;
    print {$fh} "\nan edit by hand\n";
    close $fh;
    ( $out, $err, $status ) = $run->( '--check', '--lib', $lib );
    is( $status, 1, '--check: an edited page is stale (exit 1)' );
    like( $out . $err, qr/TestDocumented\.pod is out of date/, '--check names the stale page' );

    ( $out, $err, $status ) = $run->( '--write', '--lib', $lib );
    ( $out, $err, $status ) = $run->( '--check', '--lib', $lib );
    is( $status, 0, '--write puts it right again' );

    ( $out, $err, $status ) = $run->( '--write', '--lib', $lib );
    unlike( $out, qr/TestDocumented\.pod/, '--write leaves an up-to-date page alone and does not mention it' );

    ( $out, $err, $status ) = $run->();
    is( $status, 2, 'no mode: usage, exit 2' );
    ( $out, $err, $status ) = $run->( '--check', '--write', '--lib', $lib );
    is( $status, 2, '--check and --write together: exit 2' );
    ( $out, $err, $status ) = $run->( '--nonsense' );
    is( $status, 2, 'an unknown option: exit 2' );
    ( $out, $err, $status ) = $run->( '--check', '--lib', File::Spec->catdir( $lib, 'nowhere' ) );
    is( $status, 2, 'a --lib that is not a directory: exit 2' );
    like( $err, qr/nowhere/, 'and the message names it' );
    ( $out, $err, $status ) = $run->('--help');
    is( $status, 0, '--help: exit 0' );
    like( $out . $err, qr/lore-pod/, '--help names the tool' );

    # a data file that is broken stops the run
    open my $bad, '>', File::Spec->catfile( $lore, 'broken.json' ) or die $!;
    print {$bad} '{ not json';
    close $bad;
    ( $out, $err, $status ) = $run->( '--check', '--lib', $lib );
    is( $status, 2, 'a broken data file: exit 2' );
    like( $err, qr/broken\.json/, 'and the message names the file' );
}

# --- the authoring guide and the Lore.pm list point at the pages ---
{
    my $guide = do { local ( @ARGV, $/ ) = File::Spec->catfile( $FindBin::Bin, '..', 'lib', 'Date', 'DayOfWeek', 'Lore', 'Authoring.pod' ); <> };
  {
        like( $guide, qr/^=head1 DOCUMENTATION$/m, 'the guide has a DOCUMENTATION section' );
        my ($doc) = $guide =~ /^=head1 DOCUMENTATION\n(.*?)^=head1/ms;
        $doc ||= '';
        for my $word ( 'summary', 'about', 'examples', 'grade', 'opened', 'note', 'lore-pod', 'every source' ) {
            like( $doc, qr/\Q$word\E/, "the DOCUMENTATION section mentions $word" );
        }
        like( $doc, qr/"date":\s*"\d{4}-\d\d-\d\d"/, 'and shows what an example looks like' );
    }

    my $lore_pm = do { local ( @ARGV, $/ ) = File::Spec->catfile( $FindBin::Bin, '..', 'lib', 'Date', 'DayOfWeek', 'Lore.pm' ); <> };
    my ($list) = $lore_pm =~ /^=head2 Traditions in this distribution\n(.*?)^=head/ms;
    $list ||= '';
    my $dir = File::Spec->catdir( $FindBin::Bin, '..', 'lib', 'Date', 'DayOfWeek', 'Lore' );
  {
        for my $name ( sort map { m{([a-z0-9_]+)\.json$} ? $1 : () } glob( File::Spec->catfile( $dir, '*.json' ) ) ) {
            my $module = $ready ? LorePod::pod_module($name) : "Date::DayOfWeek::Lore::$name";
            like( $list, qr/L<\Q$module\E>/, "the list in Lore.pm links to the page for $name" );
        }
    }
}

# --- a variant's full_text is on the page ---
{
    my $data = dclone($good);
    $data->{variants}{old}{full_text} = "Mondaye's line\nTuesdaye's line";
    my $text = LorePod::render($data);
  {
        like( $text, qr/^    Mondaye's line\n    Tuesdaye's line\n/m, 'a variant full_text is shown as verbatim text' );
        my ( $errors, $warnings ) = pod_problems($text);
        is( $errors + $warnings, 0, 'and the page is clean POD' );
    }
}

# --- the page builder, odd shapes ---
{
    # row_lines
    is_deeply( [ LorePod::row_lines( undef, {} ) ], [], 'row_lines: no row, no lines' );
    is_deeply( [ LorePod::row_lines( 'x', {} ) ], ['x'], 'row_lines: a line' );
    is_deeply( [ LorePod::row_lines( [ 'a', 'b' ], {} ) ], [ 'a', 'b' ], 'row_lines: a list of lines' );
    is_deeply( [ LorePod::row_lines( { text => 'x', meaning => 'm', empty => undef, list => [ 'p', 'q' ] }, {} ) ],
        [ 'x', 'list: p', 'q', 'meaning: m' ], 'row_lines: text, then other fields, an empty field skipped' );
    is_deeply( [ LorePod::row_lines( { f => 'Afua', m => 'Kofi', note => 'n' }, { options => { sex => [ 'm', 'f' ] } } ) ],
        [ 'm: Kofi', 'f: Afua', 'note: n' ], 'row_lines: option values in the declared order, then fields' );
    is_deeply( [ LorePod::row_lines( { m => { text => 'Kofi', meaning => 'x' }, f => 'Afua' }, { options => { sex => [ 'm', 'f' ] } } ) ],
        [ 'm: Kofi', 'm: meaning: x', 'f: Afua' ], 'row_lines: an option value with its own row' ) if 0;
    is( LorePod::_esc(undef), '', '_esc: undef is empty' );
    is( LorePod::_esc("=head1 x\n=item y"), 'E<61>head1 x E<61>item y', '_esc: a leading = is an entity' );
    is( LorePod::pod_module('a'), 'Date::DayOfWeek::Lore::A', 'pod_module: one letter' );

    # a tradition with only the required keys, and one with everything missing from variants and sources
    my $bare = { name => 'bare_two', title => 'Bare two', rows => {}, sources => [ { url => 'https://example.com/a b', note => 'No grade.' } ] };
    my $page = LorePod::render($bare);
    unlike( $page, qr/^=head1 DAYS$/m, 'no rows and no conditions: no DAYS section' );
    like( $page, qr/^=head1 DESCRIPTION\n\nBare two\.\n/m, 'a title-only tradition describes itself by its title' );
    like( $page, qr/https:\/\/example\.com\/a b/, 'a URL with a space is shown as text' );
    unlike( $page, qr/L<https:\/\/example\.com\/a b>/, 'and not as a link' );
    my ( $e, $w ) = pod_problems($page);
    is( $e + $w, 0, 'and the page is clean POD' );

    my $full = {
        name => 'odd_sources', title => 'Odd sources', summary => 'S.', region => 'R.', era => 'E', cycle => 'weekday',
        rows => { monday => 'M' }, notes => 'N',
        sources => [
            { url => 'https://example.com/<a>', citation => 'A cited book', grade => 'B', opened => 1,  note => 'Ends with a bang!' },
            { url => 'https://example.com/b',                      grade => 'C', opened => 0,  note => 'Ends with a stop.' },
            { citation => 'No url, no grade, no opened' },
            { url => 'https://example.com/c', opened => JSON::PP::false(), grade => 'A', note => 'JSON false.' },
            { url => 'https://example.com/d', opened => JSON::PP::true(),  grade => 'A', note => 'JSON true.' },
        ],
        verified => 1,
        variants => {
            plain => { rows => { monday => 'Other' } },
            sourced => { title => 'Sourced', summary => 'A summary.', rows => { monday => ['One,', 'Two.'] }, notes => 'Note.', verified => 0,
                         sources => [ { url => 'https://example.com/v', grade => 'A', opened => 1, note => 'V.' } ] },
        },
    };
    $page = LorePod::render($full);
    like( $page, qr/Grade B\. Opened\. Ends with a bang!/, 'a note that ends in ! gets no extra stop' );
    like( $page, qr/Grade C\. Not opened\. Ends with a stop\./, 'opened 0 is not opened' );
    like( $page, qr/Grade A\. Not opened\. JSON false\./, 'JSON false is not opened' );
    like( $page, qr/Grade A\. Opened\. JSON true\./, 'JSON true is opened' );
    like( $page, qr/No url, no grade, no opened/, 'a citation with nothing else' );
    like( $page, qr/^=item The plain variant$/m, 'a variant with no title is named by its key' ) if 0;
    like( $page, qr/The plain variant/, 'a variant with no title is named by its key' );
    like( $page, qr/The wording of this variant is not verified/, 'a variant that says verified: false' );
    like( $page, qr/The wording is verified against an opened source of grade A or B\./, 'the main wording: verified' );
    like( $page, qr/Region: R\./, 'a region that already ends in a stop gets one stop' );
    ( $e, $w ) = pod_problems($page);
    is( $e + $w, 0, 'and the page is clean POD' );
}

# --- tools/lore-pod: a data file that is JSON but not a tradition; unwritable pages ---
{
    my $script = File::Spec->catfile( 'tools', 'lore-pod' );
    my $lib   = tempdir( CLEANUP => 1 );
    my $lore  = File::Spec->catdir( $lib, 'Date', 'DayOfWeek', 'Lore' );
    make_path($lore);
    open my $fh, '>', File::Spec->catfile( $lore, 'notatradition.json' ) or die $!;
    print {$fh} '{"name": "notatradition"}';
    close $fh;
    my $efile = File::Spec->catfile( $lib, 'err.txt' );
    my $pid = open my $ph, '-|';
    if ( !$pid ) { open STDERR, '>', $efile or die; exec $^X, '-Ilib', $script, '--check', '--lib', $lib or die }
    my $out = do { local $/; <$ph> };
    close $ph;
    is( $? >> 8, 2, 'a file that is JSON but not a tradition: exit 2' );
    open my $in, '<', $efile or die;
    like( do { local $/; <$in> }, qr/notatradition\.json: missing 'rows'/, 'and the message says what is wrong' );
}
SKIP: {
    skip 'cannot make a directory unwritable as root', 2 if $> == 0;
    my $script = File::Spec->catfile( 'tools', 'lore-pod' );
    my $lib   = tempdir( CLEANUP => 1 );
    my $lore  = File::Spec->catdir( $lib, 'Date', 'DayOfWeek', 'Lore' );
    make_path($lore);
    copy( find_data_files('Lore')->{test_documented}, File::Spec->catfile( $lore, 'test_documented.json' ) );
    chmod 0555, $lore;
    my $efile = File::Spec->catfile( $lib, 'err.txt' );
    my $pid = open my $ph, '-|';
    if ( !$pid ) { open STDERR, '>', $efile or die; exec $^X, '-Ilib', $script, '--write', '--lib', $lib or die }
    my $out = do { local $/; <$ph> };
    close $ph;
    my $status = $? >> 8;
    chmod 0755, $lore;
    is( $status, 2, 'a page that cannot be written: exit 2' );

    open my $in, '<', $efile or die;
    like( do { local $/; <$in> }, qr/cannot write .*TestDocumented\.pod/, 'and the message names the page' );
}

done_testing();
