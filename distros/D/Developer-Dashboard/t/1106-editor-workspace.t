use strict;
use warnings;
use utf8;

# Issue 303: the Editor Workspace layout for the browser dashboard
# editor, built from the design chosen on issue 302 (Proposal 1).
# The editor page gains a permanent section rail on the left listing
# the sections in emit order (TITLE, ICON, HEAD, BOOKMARK, NOTE,
# STASH, HTML, then CODE1 upward), each with a one-line purpose and
# its true state on the page (present, present and empty, or
# missing); the centre shows the page's real blocks, with the
# missing first-page sections (HEAD, HTML, CODE1) presented as
# addable in place, never as existing empty blocks; a guidance panel
# explains block editing. ICON, BOOKMARK and NOTE are rail-only;
# HEAD, HTML and CODE1 are the centre-addable set, and HEAD can also
# be added from the rail.
#
# These pins drive the real page through the web surface, the way
# t/137 drives it: a fresh home serves the blank editor at the root
# route, and a saved page opens at its edit route. Assertions sit at
# the level of the criteria - section names in order, the criteria's
# own state words, add controls as elements carrying an add action
# (a button, a link, or a block with an action attached - mere
# prose does not count, per the ruling on this ticket), the
# guidance statements - never at invented class names or markup
# spellings. The rail is
# located structurally: the shortest in-order chain of the eight
# section names in the page's visible text (script, style, the page
# title element and the source textarea removed), which only the
# rail can form, because the guidance's Tab sequence carries no ICON
# and names HEAD outside its order.
#
# One stated limit: requirement 6 (the rail and panel fold on narrow
# screens) is pinned at the level a server-side test can hold - the
# page's inline style carries a max-width media rule that folds the
# very containers the rail and the guidance stand in. What a real
# narrow viewport renders is beyond this pin.

use File::Spec;
use File::Temp qw(tempdir);
use Test::More;
use URI::Escape qw(uri_escape);

use FindBin qw($Bin);
use lib "$Bin/lib";
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS};
delete local $ENV{DEVELOPER_DASHBOARD_SSL_PROXIED};
chdir $home or die "Unable to chdir to $home: $!";

my $paths    = Developer::Dashboard::PathRegistry->new( home => $home );
my $files    = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $store    = Developer::Dashboard::PageStore->new( paths => $paths );
my $config   = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $auth     = Developer::Dashboard::Auth->new( files => $files, paths => $paths );
my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
my $app      = Developer::Dashboard::Web::App->new(
    auth     => $auth,
    config   => $config,
    pages    => $store,
    sessions => $sessions,
);

sub _drain {
    my ($body) = @_;
    return $body if ref($body) ne 'HASH' || ref( $body->{stream} ) ne 'CODE';
    my $out = '';
    $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
    return $out;
}

sub _get {
    my ($path) = @_;
    my $r = $app->handle(
        path        => $path,
        remote_addr => '127.0.0.1',
        headers     => { host => '127.0.0.1' },
    );
    return ( $r->[0], _drain( $r->[2] ) );
}

# The page's document source, from the mirrored source textarea,
# with the HTML entities the editor escapes reversed.
sub _source_of {
    my ($html) = @_;
    return undef
      if $html !~ /<textarea class="instruction-source"[^>]*>(.*?)<\/textarea>/s;
    my $src = $1;
    $src =~ s/&lt;/</g;
    $src =~ s/&gt;/>/g;
    $src =~ s/&amp;/&/g;
    return $src;
}

# The document's blocks as [name, body] pairs, split on the legacy
# separator line, each block labelled from its first line.
sub _blocks_of {
    my ($src) = @_;
    my @blocks;
    for my $chunk ( split /^:[-]+:\s*$/m, $src ) {
        $chunk =~ s/\A\s+//;
        $chunk =~ s/\s+\z//;
        next if $chunk eq '';
        my ( $first, $rest ) = split /\n/, $chunk, 2;
        my ($name) = $first =~ /^([A-Za-z]+\d*)\s*:/;
        next if !defined $name;
        my $body = $first;
        $body =~ s/^[A-Za-z]+\d*\s*:\s*//;
        $body = $body . ( defined $rest ? "\n$rest" : '' );
        $body =~ s/\s+\z//;
        push @blocks, [ uc $name, $body ];
    }
    return \@blocks;
}

# The page reduced for the prose assertions: the style block kept
# apart, the body with script blocks and the source textarea
# removed, then stripped to text alongside a map from each text
# offset to its offset in the body markup.
sub _reduce {
    my ($html) = @_;
    my ($style) = $html =~ /<style[^>]*>(.*?)<\/style>/s;
    my ($body)  = $html =~ /<body[^>]*>(.*)<\/body>/s;
    $body = defined $body ? $body : '';
    $body =~ s/<script\b.*?<\/script>//gs;
    $body =~ s/<textarea\b[^>]*>.*?<\/textarea>//gs;
    my ( $text, @map );
    my $pos = 0;
    while ( $pos < length $body ) {
        if ( substr( $body, $pos, 1 ) eq '<' ) {
            my $end = index( $body, '>', $pos );
            last if $end < 0;
            $pos = $end + 1;
            $text .= ' ';
            push @map, $pos;
            next;
        }
        $text .= substr( $body, $pos, 1 );
        push @map, $pos;
        $pos++;
    }
    $text =~ s/\s+/ /g;
    return ( $text, \@map, defined $style ? $style : '', $body );
}

# An in-order chain of the given names in the text, as a list of
# [name, start, end] triples, or undef when no chain forms.
# Consecutive names in a chain stand at most a page entry apart -
# a longer gap is prose between regions, not an entry following
# its neighbour, and disqualifies the pairing. When a scorer is
# given it rates each complete chain and the highest score wins,
# with the shortest span breaking ties; without one the shortest
# chain wins outright.
my $CHAIN_GAP_MAX = 200;

sub _chain {
    my ( $text, $names, $scorer ) = @_;
    my @names = @$names;
    my @hits;
    for my $name (@names) {
        my @pos;
        my $i = 0;
        while ( ( $i = index( $text, $name, $i ) ) >= 0 ) {
            my $before = $i > 0 ? substr( $text, $i - 1, 1 ) : ' ';
            my $after = substr( $text, $i + length $name, 1 );
            push @pos, $i
              if $before !~ /[A-Za-z0-9]/ && $after !~ /[A-Za-z0-9]/;
            $i++;
        }
        return undef if !@pos;
        push @hits, \@pos;
    }
    my $best;
    my @walk;
    my $walk;
    $walk = sub {
        my ( $depth, $from ) = @_;
        if ( $depth == @names ) {
            my $span  = $walk[-1][1] - $walk[0][1];
            my $score = defined $scorer ? $scorer->( $text, \@walk ) : 0;
            $best = [ $score, $span, [@walk] ]
              if !defined $best
              || $score > $best->[0]
              || ( $score == $best->[0] && $span < $best->[1] );
            return;
        }
        for my $p ( @{ $hits[$depth] } ) {
            next if $depth > 0 && ( $p < $from || $p - $from > $CHAIN_GAP_MAX );
            push @walk, [ $names[$depth], $p, $p + length $names[$depth] ];
            $walk->( $depth + 1, $p + length $names[$depth] );
            pop @walk;
        }
    };
    $walk->( 0, 0 );
    return undef if !defined $best;
    return $best->[2];
}

# The rail: the emit-order chain whose entries carry the sections'
# states - the chain scorer counts the state words in the text each
# entry owns, so a bare list of the names (an intro sentence naming
# the order, say) never outranks the entries themselves. The
# chain is extended by a CODE2 entry when the page carries one,
# with the text segment each entry owns (its own text up to the
# next entry, or the chain's end plus a margin).
sub _rail {
    my ($text) = @_;
    my $chain = _chain(
        $text,
        [qw(TITLE ICON HEAD BOOKMARK NOTE STASH HTML CODE1)],
        sub {
            my ( $t, $walk ) = @_;
            my $score = 0;
            for my $i ( 0 .. $#$walk ) {
                my $from = $walk->[$i][2];
                my $to = $i < $#$walk ? $walk->[ $i + 1 ][1] : $from + 40;
                $score += scalar( () = substr( $t, $from, $to - $from ) =~ /\b(?:present|missing|empty)\b/gi );
            }
            return $score;
        },
    );
    return undef if !defined $chain;
    my @entries = @$chain;
    my $tail = substr( $text, $entries[-1][2], 160 );
    if ( $tail =~ /\A(.{0,160}?)(\bCODE2\b)/s ) {
        my $at = $entries[-1][2] + length $1;
        # A CODE2 named in an entry's own prose ('then CODE2
        # upward') is a mention, not an entry: the extension
        # stands only when a state word follows the name closely,
        # as it does for every real entry.
        my $after = substr( $text, $at + 5, 80 );
        push @entries, [ 'CODE2', $at, $at + 5 ]
          if $after =~ /\b(?:present|missing|empty)\b/i;
    }
    my %segment;
    for my $i ( 0 .. $#entries ) {
        my $from = $entries[$i][1];
        my $to = $i < $#entries ? $entries[ $i + 1 ][1] : $entries[$i][2] + 160;
        $segment{ $entries[$i][0] } = substr( $text, $from, $to - $from );
    }
    return {
        start   => $entries[0][1],
        end     => $entries[-1][2],
        segment => \%segment,
        names   => [ map { $_->[0] } @entries ],
    };
}

# The add controls on the page, under the ruling on this ticket:
# addable must be functional, so a control is an element carrying
# an add action - a button, a link, or any element with an action
# attached (an onclick handler, a data-action or data-add
# attribute, or a button role) - whose text names a section
# together with the word add. Mere prose naming an add does not
# count. Each control is returned with the markup offset it
# stands at.
sub _add_controls {
    my ($body) = @_;
    my @controls;
    my %seen;
    my $record = sub {
        my ( $inner, $at ) = @_;
        return if $seen{$at}++;
        $inner =~ s/<[^>]+>/ /g;
        $inner =~ s/\s+/ /g;
        return if $inner !~ /\badd\b/i;
        for my $name (qw(TITLE ICON HEAD BOOKMARK NOTE STASH HTML CODE1 CODE2)) {
            push @controls, { name => $name, at => $at, text => $inner }
              if $inner =~ /\b$name\b/;
        }
    };
    while ( $body =~ /<(button|a)\b[^>]*>(.*?)<\/\1>/gs ) {
        $record->( $2, $-[0] );
    }
    while ( $body =~ /<([a-z0-9]+)\b[^>]*\b(?:onclick|data-action|data-add|role="button")[^>]*>(.*?)<\/\1>/gs ) {
        $record->( $2, $-[0] );
    }
    return \@controls;
}

# The class or id token of the nearest enclosing container element
# at or before a markup offset.
sub _container_token {
    my ( $body, $at ) = @_;
    my $before = substr( $body, 0, $at );
    my $token;
    while ( $before =~ /<(div|aside|section|nav|main)\b([^>]*)>/g ) {
        my $attrs = $2;
        if ( $attrs =~ /\bclass="([^"]+)"/ ) {
            my ($first) = split /\s+/, $1;
            $token = $first;
        }
        elsif ( $attrs =~ /\bid="([^"]+)"/ ) {
            $token = $1;
        }
    }
    return $token;
}

# ----------------------------------------------------------------
# The first run: the blank editor at the root route.
# ----------------------------------------------------------------
my ( $status, $html ) = _get('/');
is( $status, 200, 'first run: the root route serves the blank editor' );

my $src = _source_of($html);
my $blocks = defined $src ? _blocks_of($src) : [];
is_deeply(
    [ map { $_->[0] } @$blocks ],
    [qw(TITLE STASH)],
    'first run: the document holds exactly the TITLE and STASH blocks'
);
is( $blocks->[0][1], 'Developer Dashboard', 'first run: the TITLE block carries its value' );
is( $blocks->[1][1], '', 'first run: the STASH block is empty' );

my ( $text, $map, $style, $body ) = _reduce($html);
my $rail = _rail($text);
ok( defined $rail, 'first run: a section rail stands in emit order' );

my %want_state = (
    TITLE => 'present', ICON => 'missing', HEAD => 'missing',
    BOOKMARK => 'missing', NOTE => 'missing', HTML => 'missing',
    CODE1 => 'missing',
);
for my $name ( sort keys %want_state ) {
    my $seg = defined $rail ? ( $rail->{segment}{$name} || '' ) : '';
    if ( $want_state{$name} eq 'present' ) {
        ok( $seg =~ /present/ && $seg !~ /missing/ && $seg !~ /empty/,
            "first run: the rail states $name present" );
    }
    else {
        ok( $seg =~ /missing/, "first run: the rail states $name missing" );
    }
}
{
    my $seg = defined $rail ? ( $rail->{segment}{STASH} || '' ) : '';
    ok( $seg =~ /present/ && $seg =~ /empty/,
        'first run: the rail states STASH present and empty' );
}
{
    my @thin = defined $rail ? () : ('the rail itself');
    if ( defined $rail ) {
        for my $name ( @{ $rail->{names} } ) {
            my $seg = $rail->{segment}{$name};
            $seg =~ s/\b$name\b//;
            $seg =~ s/\b(present|missing|empty)\b//gi;
            my @words = grep { length } split /\s+/, $seg;
            push @thin, $name if @words < 3;
        }
    }
    is_deeply( \@thin, [], 'first run: every rail entry carries a one-line purpose' )
      or diag( 'entries without a purpose line: ' . join( ', ', @thin ) );
}

my $controls = _add_controls($body);
my $rail_markup_from = defined $rail ? $map->[ $rail->{start} ] : -1;
my $rail_markup_to   = defined $rail ? $map->[ $rail->{end} ]   : -1;
{
    my ($head_rail) = grep { $_->{name} eq 'HEAD' && $_->{at} >= $rail_markup_from && $_->{at} <= $rail_markup_to } @$controls;
    ok( defined $head_rail, 'first run: HEAD can be added from the rail' );
    my ($html_add) = grep { $_->{name} eq 'HTML' && $_->{at} > $rail_markup_to } @$controls;
    ok( defined $html_add, 'first run: HTML is presented as addable in the centre' );
    my ($code_add) = grep { $_->{name} eq 'CODE1' && $_->{at} > $rail_markup_to } @$controls;
    ok( defined $code_add, 'first run: CODE1 is presented as addable in the centre' );
    my @rail_only = grep { $_->{name} =~ /\A(ICON|BOOKMARK|NOTE)\z/ } @$controls;
    is_deeply( \@rail_only, [], 'first run: ICON, BOOKMARK and NOTE have no add control - rail only' );
}
{
    my $seg = defined $rail ? ( $rail->{segment}{HEAD} || '' ) : '';
    ok( $seg =~ /tab/i && $seg =~ /never|not|no\b/i,
        'first run: the rail states that Tab never seeds HEAD' );
}

{
    my $tab = _chain( $text, [qw(TITLE BOOKMARK NOTE STASH HTML CODE1 CODE2)] );
    ok( defined $tab, 'guidance: the panel states the full Tab seeding sequence in order' );
    my $disjoint = defined $tab && defined $rail
      && ( $tab->[-1][2] < $rail->{start} || $tab->[0][1] > $rail->{end} );
    ok( $disjoint, 'guidance: the panel is a region of its own, apart from the rail' );
    my $window = '';
    if ( defined $tab ) {
        my $from = $tab->[0][1] - 240;
        $from = 0 if $from < 0;
        $window = substr( $text, $from, $tab->[-1][2] - $from + 240 );
    }
    ok( $window =~ /first line/ && $window =~ /directive|label/i,
        'guidance: the panel states blocks are labelled from the first line' );
    ok( $window =~ /never[^.]{0,80}HEAD|HEAD[^.]{0,80}never/is,
        'guidance: the panel states Tab never creates a HEAD block' );
}

unlike( $html, qr/<link\b[^>]*stylesheet/i, 'the editor page introduces no external stylesheet' );
like( $html, qr/id="instruction-blocks"/, 'the editor block stack stands inside the workspace' );

{
    my ($media) = $style =~ /(\@media[^{]*\{(?:[^{]|\{[^{]*\})*\})/s;
    ok( defined $media && $media =~ /max-width/, 'narrow screens: a max-width media rule stands in the inline style' );
    my $rail_token = defined $rail ? _container_token( $body, $rail_markup_from ) : undef;
    ok( defined $rail_token && defined $media && index( $media, $rail_token ) >= 0,
        'narrow screens: the media rule folds the rail container' );
    my $tab = _chain( $text, [qw(TITLE BOOKMARK NOTE STASH HTML CODE1 CODE2)] );
    my $panel_token = defined $tab ? _container_token( $body, $map->[ $tab->[0][1] ] ) : undef;
    ok( defined $panel_token && defined $media && index( $media, $panel_token ) >= 0 && $media =~ /display\s*:\s*none/,
        'narrow screens: the media rule folds the guidance container away' );
}

# ----------------------------------------------------------------
# An existing page opens in the same workspace, with true states.
# ----------------------------------------------------------------
my $page = Developer::Dashboard::PageDocument->new(
    id          => 'workspacepage',
    title       => 'Workspace Page',
    description => 'A note body',
    layout      => { body => '<p>body</p>' },
    state       => { project => 'demo' },
    meta        => { codes => [
        { id => 'CODE1', body => 'print 1' },
        { id => 'CODE2', body => 'print 2' },
    ] },
);
$store->save_page($page);

my ( $status_b, $html_b ) = _get('/app/workspacepage/edit');
is( $status_b, 200, 'existing page: its editor opens in the workspace' );
my $src_b = _source_of($html_b);
my $blocks_b = defined $src_b ? _blocks_of($src_b) : [];
is_deeply(
    [ map { $_->[0] } @$blocks_b ],
    [qw(TITLE BOOKMARK NOTE STASH HTML CODE1 CODE2)],
    'existing page: the centre document holds the page\'s own blocks'
);

my ( $text_b, $map_b, $style_b, $body_b ) = _reduce($html_b);
my $rail_b = _rail($text_b);
ok( defined $rail_b, 'existing page: a section rail stands in emit order' );
for my $name (qw(TITLE BOOKMARK NOTE HTML CODE1 CODE2)) {
    my $seg = defined $rail_b ? ( $rail_b->{segment}{$name} || '' ) : '';
    ok( $seg =~ /present/ && $seg !~ /missing/, "existing page: the rail states $name present" );
}
for my $name (qw(ICON HEAD)) {
    my $seg = defined $rail_b ? ( $rail_b->{segment}{$name} || '' ) : '';
    ok( $seg =~ /missing/, "existing page: the rail states $name missing" );
}
{
    my $seg = defined $rail_b ? ( $rail_b->{segment}{STASH} || '' ) : '';
    ok( $seg =~ /present/ && $seg !~ /empty/, 'existing page: the rail states STASH present, not empty' );
    my $rail_text = defined $rail_b
      ? substr( $text_b, $rail_b->{start}, $rail_b->{end} - $rail_b->{start} + 160 )
      : undef;
    ok( defined $rail_text && $rail_text !~ /\bCODE3\b/,
        'existing page: the rail does not enumerate CODE3 as missing' );
}
{
    my $controls_b = _add_controls($body_b);
    my @gone = grep { $_->{name} =~ /\A(HTML|CODE1)\z/ } @$controls_b;
    is_deeply( \@gone, [], 'existing page: sections the page has are no longer offered as addable' );
    my ($head_add) = grep { $_->{name} eq 'HEAD' } @$controls_b;
    ok( defined $head_add, 'existing page: HEAD is still addable from the rail' );
}

# ----------------------------------------------------------------
# Save behaviour is unchanged: the workspace is presentation only.
# ----------------------------------------------------------------
{
    my $r = $app->handle(
        path        => '/app/workspacepage/edit',
        method      => 'POST',
        body        => 'instruction=' . uri_escape($src_b) . '&mode=edit',
        remote_addr => '127.0.0.1',
        headers     => { host => '127.0.0.1' },
    );
    is( $r->[0], 200, 'save: posting the workspace page\'s source back is accepted' );
    my ( $status_s, $saved_src ) = _get('/app/workspacepage/source');
    is( $status_s, 200, 'save: the saved page\'s source route answers' );
    is( $saved_src, $src_b, 'save: the saved source is exactly the document - no workspace markup is written into the page' );
    my ( undef, $html_b2 ) = _get('/app/workspacepage/edit');
    my ( $text_b2, undef, undef, undef ) = _reduce($html_b2);
    my $rail_b2 = _rail($text_b2);
    my $seg = defined $rail_b2 ? ( $rail_b2->{segment}{HEAD} || '' ) : '';
    ok( $seg =~ /missing/, 'save: the reopened page shows the same true states' );
}

done_testing();

__END__

=pod

=head1 NAME

t/1106-editor-workspace.t - the Editor Workspace layout of the browser dashboard editor

=head1 PURPOSE

Pins issue 303: the editor page presents the page's sections in a
workspace - a section rail in emit order with purposes and true
states, the real blocks in the centre with the missing first-page
sections addable in place, and a guidance panel - while the
document model and save behaviour stay exactly as they were.

=head1 WHY IT EXISTS

On a fresh install the blank editor showed one empty box and one
hint line: the page's section structure was invisible, and HEAD
could not be discovered at all, since Tab never seeds it and
nothing mentioned it. The chosen design (issue 302, Proposal 1)
makes the structure visible without touching the document: the
rail and the panel are presentation, the centre holds the page's
real blocks, and a missing section is an invitation to add, never
a block that already exists. These pins hold that contract at the
level of the acceptance criteria, driving the real page through
the web surface.

=head1 WHEN TO USE

Run this file when changing the editor page's rendering in
Web/App.pm (the edit view and the blank editor response), the
section model or emit order, the Tab seeding sequence, or the save
and source routes for a page.

=head1 HOW TO USE

Run it under prove from the repository root:

  prove -Ilib -Iblib/lib -Iblib/arch t/1106-editor-workspace.t

The file builds its own fixture home, serves the blank editor at
the root route on the fresh home, then saves a page with a spread
of sections and opens its editor, and finally posts the page's
source back to prove the save writes the document only.

=head1 WHAT USES IT

The release metadata suite (t/15) requires the full POD heads this
file carries. The neighbouring editor and web suites (t/137,
t/101, t/1090) cover the adjacent surfaces.

=head1 EXAMPLES

Example: on the blank page the rail states TITLE present, STASH
present and empty, and HEAD, HTML and CODE1 missing; HEAD carries
an add control inside the rail, HTML and CODE1 carry theirs in the
centre, and the saved source of any page edited in the workspace
is byte-for-byte the document that was posted.

=cut
