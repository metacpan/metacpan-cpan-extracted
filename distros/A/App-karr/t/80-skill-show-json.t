#!/usr/bin/env perl
# Finding and showing the bundled skill: show --json (k79), where the content
# comes from (k146), usage errors (k76) and command coverage in the shipped
# docs (k136). Each was a file of its own (k402).
use strict;
use warnings;
use Test::More;
use lib 't/lib';

#### from t/80-skill-show-json.t ####
{
  package T80;
  use Test::More;

use TestEnv;    # k370: child karr processes load the test sandbox guard
use TestKarr ();
use File::Temp qw( tempdir );
use Cwd qw( abs_path );
use Path::Tiny qw( path );
use Encode qw( encode_utf8 decode FB_CROAK LEAVE_SRC );
use JSON::MaybeXS qw( decode_json );
use App::karr::Cmd::Skill;

# Ticket #79: `karr skill show --json` printed the raw skill Markdown, byte for
# byte identical to `karr skill show`, so the flag was ignored and the output
# was not JSON at all (probed pre-fix: `diff <(karr skill show) <(karr skill
# show --json)` empty, decode_json on it dies "malformed number ... before
# '---\nname: karr'"). Its siblings `skill check --json` and `skill install
# --json` were already correct, so only this one action was wrong.
#
# The second half of this file guards the character/octet boundary
# (App::karr::Encoding, tickets #53/#63). _skill_content hands back decoded
# characters and Role::Output::print_json is character-level too, so exactly
# one encode may happen between the share file and the terminal -- the
# :encoding(UTF-8) layer F<bin/karr> installs. See t/146-init-skill-write-in-place.t for
# the same property on the plain branch.
#
# Written with \x{} escapes so the expectation does not depend on the source
# encoding of this test file.
my $SKILL_TEXT = "# karr \x{2014} skill\n\nBl\x{00f6}cke \x{2026} \x{00fc}ml\x{00e4}ute\n";

my $ROOT = abs_path('.');

# Captured with the layer F<bin/karr> installs
# (App::karr::Encoding::enable_std_utf8): reopening STDOUT drops it, so without
# restoring it the capture would not be the bytes a caller actually sees.
# $out therefore holds octets, exactly like t/51-json-output.t.
#
# Since the split into kanban-issues-karr-coordination and
# kanban-issues-karr-ticket, show prints one skill's SKILL.md when named and
# all of them otherwise, and --json is always an array of {skill, content}.
# The in-process runs name the ticket skill, the one planted below.
my $SKILL = 'kanban-issues-karr-ticket';

sub run_skill_show {
    my (@cmd_opts) = @_;
    # The #285 layout: the skill is a directory, and show prints its SKILL.md.
    my $dir  = tempdir( CLEANUP => 1 );
    my $file = path($dir)->child("$SKILL/SKILL.md");
    $file->parent->mkpath;
    $file->spew_utf8($SKILL_TEXT);

    require File::ShareDir;
    no warnings 'redefine';
    local *File::ShareDir::dist_dir = sub { return $dir };

    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, $_[0] };

    open my $capture, '>:encoding(UTF-8)', \my $out
        or die "cannot open in-memory handle: $!";
    my $prev = select $capture;
    my $ok   = eval {
        App::karr::Cmd::Skill->new(@cmd_opts)->execute( [ 'show', $SKILL ], [] );
        1;
    };
    my $err = $@;
    select $prev;
    close $capture;
    die $err unless $ok;

    return ( $out, \@warnings );
}

subtest 'skill show --json emits JSON, not raw Markdown' => sub {
    my ( $out, $warnings ) = run_skill_show( json => 1 );

    unlike $out, qr/\A---\nname: karr/,
        'the payload no longer starts with the raw skill frontmatter';

    my $data = eval { decode_json($out) };
    ok !$@, 'the payload parses as JSON' or diag "decode_json said: $@\nraw: $out";
    is ref($data), 'ARRAY', 'it is a JSON array';
    is scalar(@{ $data || [] }), 1, 'with one entry for the one skill named';
    is ref( $data->[0] ), 'HASH', 'which is an object';
    is_deeply [ sort keys %{ $data->[0] || {} } ], [ 'content', 'skill' ],
        'with the keys "content" and "skill"';
    is $data->[0]{skill}, $SKILL, 'naming the skill it holds';
    is scalar(@$warnings), 0, 'no warnings emitted' or diag "@$warnings";
};

subtest 'the JSON payload carries the skill content, encoded exactly once' => sub {
    my ($json_out)  = run_skill_show( json => 1 );
    my ($plain_out) = run_skill_show();

    # decode_json is octet-level, and $json_out is what actually reached the
    # handle, so this asserts on the bytes rather than on an identity round
    # trip through the same codec that produced them (the #63 lesson).
    my $data = decode_json($json_out)->[0];

    is $data->{content}, $SKILL_TEXT,
        'the decoded content is the skill text, character for character';
    is encode_utf8( $data->{content} ), $plain_out,
        'and re-encoding it reproduces the plain-output bytes byte for byte';

    # The failure mode a second encode anywhere on the JSON path would produce:
    # bytes that are still valid UTF-8 but decode to the mojibake of the text.
    my $decoded_once = eval { decode( 'UTF-8', $json_out, FB_CROAK | LEAVE_SRC ) };
    ok defined $decoded_once, 'stdout decodes as UTF-8 exactly once';
    unlike $decoded_once, qr/\x{00e2}\x{0080}\x{0094}/,
        'the em dash did not survive as double-encoded bytes';
};

subtest 'karr skill show --json through the CLI' => sub {
    my @skills = App::karr::Cmd::Skill->_skill_names;
    my @missing = grep { !path($ROOT)->child("share/$_/SKILL.md")->exists } @skills;
    plan skip_all => "no share/@missing/SKILL.md in this checkout" if @missing;

    # In-process (t/lib/TestKarr.pm, k402); the k146 part below runs
    # `karr skill show` as a real process.
    my $run = sub { return TestKarr::run_karr( $ROOT, @_ ) };

    my $plain = $run->( 'skill', 'show' );
    my $json  = $run->( 'skill', 'show', '--json' );

    is $json->{exit}, 0, 'karr skill show --json exits 0' or diag $json->{stderr};
    isnt $json->{stdout}, $plain->{stdout},
        '--json output is no longer identical to the plain output';

    my $data = eval { decode_json( $json->{stdout} ) };
    ok !$@, 'the CLI payload parses as JSON'
        or diag "decode_json said: $@";
    is_deeply [ map { $_->{skill} } @{ $data || [] } ], \@skills,
        'one entry per bundled skill, in the order show prints them';
    is join( "\n", map { encode_utf8( $_->{content} ) } @{ $data || [] } ), $plain->{stdout},
        'their contents re-encode to exactly the bytes karr skill show prints';
    unlike $json->{stderr}, qr/Wide character/, 'no wide-character warning on the CLI path';

    # The pair for each skill named.
    for my $skill (@skills) {
        my $one_plain = TestKarr::run_karr( $ROOT, 'skill', 'show', $skill );
        my $one_json  = TestKarr::run_karr( $ROOT, 'skill', 'show', $skill, '--json' );
        is $one_json->{exit}, 0, "show $skill --json exits 0" or diag $one_json->{stderr};
        my $one = eval { decode_json( $one_json->{stdout} ) } || [];
        is scalar(@$one), 1, "show $skill --json holds one entry";
        is encode_utf8( $one->[0]{content} // '' ), $one_plain->{stdout},
            "and its content is what show $skill prints";
    }
};

subtest 'show with an unknown skill name is a usage error' => sub {
    my $rv = TestKarr::run_karr( $ROOT, 'skill', 'show', 'kanban-issues-karr-cli' );
    is $rv->{exit}, 2, 'exit 2 (ADR 0002)';
    like $rv->{stderr}, qr/Unknown skill: kanban-issues-karr-cli/, 'naming the rejected name';
    like $rv->{stderr}, qr/kanban-issues-karr-ticket/, 'and the known ones';
    is $rv->{stdout}, '', 'nothing on stdout';
};
}

#### from t/26-skill-share-dir.t ####
{
  package T26;
  use Test::More;

use TestEnv;    # k370: child karr processes load the test sandbox guard
use TestKarr ();
use File::Temp qw( tempdir );
use Cwd qw( abs_path getcwd );
use IPC::Open3 qw( open3 );
use Symbol qw( gensym );
use Path::Tiny qw( path );

use App::karr::Cmd::Init;
use App::karr::Cmd::Skill;

# Where `karr` gets the bundled skill from, for both commands that need it.
#
# There are two places to look and they are tried in order: File::ShareDir,
# which is where share/<skill>/ lands once the dist is
# installed, and -- when it is not, i.e. a checkout being run with -Ilib --
# share/ in that checkout. Both are exercised below, because the second one is
# the half that can fail invisibly: `karr skill show` would print a stale or
# missing file rather than say anything, and `karr init --claude-skill` would
# install one.
#
# Until ticket #146 this file pinned two names, App::karr::Cmd::Init's
# _find_skill_source and App::karr::Cmd::Skill's _skill_content, which were the
# same sub twice over: byte-identical apart from the $INC key each used to find
# its own source tree for the development fallback. They are one method on
# App::karr::Role::SkillFile now, next to the _write_skill that ticket #145
# collapsed the same way, and the anchor is the role's own file -- the one file
# of this dist that is certain to be loaded whenever either command asks.
# The tests still ask through both classes: one implementation is the claim
# being made, not a reason to stop checking that both commands get it.
#
# Since ticket #285 the skill is a directory -- SKILL.md plus references/*.md
# -- and the lookup finds that directory: _skill_content is still SKILL.md
# (what `karr skill show` prints) and _skill_files is every *.md under it,
# walked rather than listed, as (relative path => content) pairs.
#
# Since the split of kanban-issues-karr-cli into kanban-issues-karr-coordination
# and kanban-issues-karr-ticket, every lookup is per skill: both take the skill
# name, and the list of names lives on the role (_skill_names). The in-process
# lookups below use one of the two names; the CLI runs at the end cover both.

my $ROOT = abs_path('.');
my $BIN  = "$ROOT/bin/karr";

# The anchor the development fallback climbs from. Named here on purpose: if it
# is ever renamed without the fallback being re-derived, this file says so
# instead of quietly testing a lookup nothing uses.
my $ANCHOR = 'App/karr/Role/SkillFile.pm';

# The directory a skill ships in, under share/ and under an installed share
# dir alike -- one of the two bundled skills, the one the lookups below ask for.
my $SKILL_DIR = 'kanban-issues-karr-ticket';
my @SKILLS    = qw( kanban-issues-karr-coordination kanban-issues-karr-ticket );

# Non-ASCII on purpose: the skill is Markdown prose full of em dashes, and both
# lookups must hand back characters (slurp_utf8), not octets -- t/146 pins what
# happens to them afterwards. Spelled with \x{} so this file needs no source
# encoding of its own.
my $SHARED_SKILL = "# karr \x{2014} from the installed share dir\n";
my $DEV_SKILL    = "# karr \x{2014} from the checkout\n\nBl\x{00f6}cke \x{2026}\n";
my %DEV_REFS     = (
    'references/cards.md'   => "# cards \x{2014} Bl\x{00f6}cke\n",
    'references/queries.md' => "# queries \x{2026}\n",
);

# Write SKILL.md (and any references) into a skill directory.
sub fill_skill_dir {
    my ( $dir, $content, %refs ) = @_;
    $dir->mkpath;
    $dir->child('SKILL.md')->spew_utf8($content);
    for my $rel ( sort keys %refs ) {
        my $file = $dir->child($rel);
        $file->parent->mkpath;
        $file->spew_utf8( $refs{$rel} );
    }
    return $dir;
}

# A share dir as File::ShareDir would report one: a directory with the bundled
# skill directory in it.
sub share_dir_holding {
    my ( $content, %refs ) = @_;
    my $dir = path( tempdir( CLEANUP => 1 ) );
    fill_skill_dir( $dir->child($SKILL_DIR), $content, %refs ) if defined $content;
    return $dir;
}

# A checkout that is not this one: the role's own file where the fallback
# expects it, and (optionally) a share/ next to lib/. Nothing is ever loaded
# out of it -- the fallback does path arithmetic on the anchor, so pointing
# %INC at that file is what moves the lookup into this tree.
sub checkout_holding {
    my ( $content, %refs ) = @_;
    my $root = path( tempdir( CLEANUP => 1 ) );
    $root->child( 'lib', $ANCHOR )->parent->mkpath;
    $root->child( 'lib', $ANCHOR )->spew_utf8("# located, never loaded\n");
    fill_skill_dir( $root->child( 'share', $SKILL_DIR ), $content, %refs )
        if defined $content;
    return $root;
}

subtest 'both commands look the skill up through one implementation' => sub {
    # The copy is what ticket #146 was about: the same lookup in two commands,
    # differing only in which $INC key it read. If someone re-inlines a private
    # one into either command, this fails.
    ok( App::karr::Cmd::Init->does('App::karr::Role::SkillFile'),
        'karr init composes the shared skill-file role' );
    ok( App::karr::Cmd::Skill->does('App::karr::Role::SkillFile'),
        'karr skill composes it too' );
    is( App::karr::Cmd::Init->can('_skill_content'),
        App::karr::Cmd::Skill->can('_skill_content'),
        'and both reach the same code, so the lookup cannot be fixed in one of them only' );
    is( App::karr::Cmd::Init->can('_skill_files'),
        App::karr::Cmd::Skill->can('_skill_files'),
        'the same for the whole-directory lookup (#285)' );
    is( App::karr::Cmd::Init->can('_skill_names'),
        App::karr::Cmd::Skill->can('_skill_names'),
        'and the one list of skill names is the same code for both' );
    is_deeply( [ App::karr::Cmd::Skill->_skill_names ], \@SKILLS,
        'which names the coordination and the ticket skill, in that order' );
    is_deeply( [ App::karr::Cmd::Skill->_retired_skill_names ], ['kanban-issues-karr-cli'],
        'and kanban-issues-karr-cli is the retired name' );

    ok( !App::karr::Cmd::Init->can('_find_skill_source'),
        'the second copy is gone rather than left behind as an alias' );

    ok( exists $INC{$ANCHOR},
        "the fallback's anchor, $ANCHOR, is a file that really is loaded" );
};

subtest 'installed dist: the content comes from File::ShareDir' => sub {
    my $dir = share_dir_holding($SHARED_SKILL);

    require File::ShareDir;
    no warnings 'redefine';
    local *File::ShareDir::dist_dir = sub { return "$dir" };

    is( App::karr::Cmd::Init->new->_skill_content($SKILL_DIR), $SHARED_SKILL,
        'init reads skill content from the share dir' );
    is( App::karr::Cmd::Skill->new->_skill_content($SKILL_DIR), $SHARED_SKILL,
        'skill command reads skill content from the share dir' );
};

subtest 'not installed: the content comes from the checkout the code was loaded from' => sub {
    my $checkout = checkout_holding($DEV_SKILL);

    require File::ShareDir;
    no warnings 'redefine';
    # What an uninstalled dist actually does: File::ShareDir finds no
    # auto/share/dist/App-karr anywhere in @INC and dies.
    local *File::ShareDir::dist_dir = sub { die "Failed to find share dir for dist 'App-karr'\n" };
    local $INC{$ANCHOR} = $checkout->child( 'lib', $ANCHOR )->stringify;

    # Equality here is also what pins the decode: $DEV_SKILL has an em dash in
    # it, so a fallback that slurped raw would come back three octets longer
    # and fail rather than quietly hand octets on to print.
    is( App::karr::Cmd::Init->new->_skill_content($SKILL_DIR), $DEV_SKILL,
        "init falls back to share/$SKILL_DIR/SKILL.md in that tree" );
    is( App::karr::Cmd::Skill->new->_skill_content($SKILL_DIR), $DEV_SKILL,
        'and so does the skill command' );
};

subtest 'the same fallback when the share dir is there but the skill is not' => sub {
    my $empty    = share_dir_holding(undef);
    my $checkout = checkout_holding($DEV_SKILL);

    require File::ShareDir;
    no warnings 'redefine';
    # The other way the first lookup comes up empty: dist_dir answers, but
    # nothing is in it. It must fall through rather than return nothing.
    local *File::ShareDir::dist_dir = sub { return "$empty" };
    local $INC{$ANCHOR} = $checkout->child( 'lib', $ANCHOR )->stringify;

    is( App::karr::Cmd::Init->new->_skill_content($SKILL_DIR), $DEV_SKILL,
        'init falls through to the checkout' );
    is( App::karr::Cmd::Skill->new->_skill_content($SKILL_DIR), $DEV_SKILL,
        'and so does the skill command' );
};

subtest 'an installed App::karr from before #285 or the split does not shadow the checkout' => sub {
    # The situation on any machine that has an older release installed: its
    # share dir answers and holds the one-file skill of that release,
    # claude-skill.md, and nothing under the skill directories. That is not
    # the skill being looked for, so it must fall through -- or a checkout
    # would silently run against the installed release's skill. The same for
    # a release from before the split, whose share dir holds only
    # kanban-issues-karr-cli/: a directory by the retired name answers for
    # nothing.
    my $old      = share_dir_holding(undef);
    my $checkout = checkout_holding($DEV_SKILL);
    $old->child('claude-skill.md')->spew_utf8("# the pre-#285 single file\n");
    fill_skill_dir( $old->child('kanban-issues-karr-cli'), "# the pre-split skill\n" );

    require File::ShareDir;
    no warnings 'redefine';
    local *File::ShareDir::dist_dir = sub { return "$old" };
    local $INC{$ANCHOR} = $checkout->child( 'lib', $ANCHOR )->stringify;

    is( App::karr::Cmd::Init->new->_skill_content($SKILL_DIR), $DEV_SKILL,
        'init falls through to the checkout' );
    is( App::karr::Cmd::Skill->new->_skill_content($SKILL_DIR), $DEV_SKILL,
        'and so does the skill command' );
};

subtest 'neither: it says so instead of returning nothing' => sub {
    my $bare = checkout_holding(undef);

    require File::ShareDir;
    no warnings 'redefine';
    local *File::ShareDir::dist_dir = sub { die "Failed to find share dir for dist 'App-karr'\n" };
    local $INC{$ANCHOR} = $bare->child( 'lib', $ANCHOR )->stringify;

    for my $class (qw( App::karr::Cmd::Init App::karr::Cmd::Skill )) {
        my $content = eval { $class->new->_skill_content($SKILL_DIR) };
        is( $content, undef, "$class returns nothing usable" );
        like( $@, qr{Could not find \Q$SKILL_DIR\E/SKILL\.md},
            "$class names the file it could not find" );
        unlike( $@, qr/ at \S+ line \d+/, "$class adds no source location" );

        my @files = eval { $class->new->_skill_files($SKILL_DIR) };
        is( scalar(@files), 0, "$class: _skill_files has nothing either" );
        like( $@, qr{Could not find \Q$SKILL_DIR\E/SKILL\.md},
            "$class: and says the same" );
    }
};

subtest '_skill_files is every *.md under the directory, as characters, in order' => sub {
    my $checkout = checkout_holding( $DEV_SKILL, %DEV_REFS );
    # Not a *.md, so not shipped: what an editor or a stray tool leaves behind
    # next to the real files must not land in anyone's .claude.
    $checkout->child( 'share', $SKILL_DIR, 'references/queries.md~' )->spew_utf8("backup\n");
    $checkout->child( 'share', $SKILL_DIR, 'notes.txt' )->spew_utf8("not shipped\n");

    require File::ShareDir;
    no warnings 'redefine';
    local *File::ShareDir::dist_dir = sub { die "Failed to find share dir for dist 'App-karr'\n" };
    local $INC{$ANCHOR} = $checkout->child( 'lib', $ANCHOR )->stringify;

    for my $class (qw( App::karr::Cmd::Init App::karr::Cmd::Skill )) {
        my @pairs = $class->new->_skill_files($SKILL_DIR);
        is_deeply(
            \@pairs,
            [ 'SKILL.md' => $DEV_SKILL,
              map { ( $_ => $DEV_REFS{$_} ) } sort keys %DEV_REFS ],
            "$class: SKILL.md first, then references/*.md in sorted order, nothing else"
        );
        my %files = @pairs;
        is( length $files{'references/cards.md'}, length $DEV_REFS{'references/cards.md'},
            "$class: a reference comes back as characters, not octets" );
    }
};

# In-process, the fallback above runs against a %INC entry this file set. That
# proves the arithmetic; it does not prove the CLI ever reaches it. Below, both
# commands are run as `karr` really runs, against a File::ShareDir that cannot
# answer -- the situation of anyone working from a checkout without the dist
# installed -- and have to come back with this checkout's share directory.
my %SHARE = map { ( $_ => path($ROOT)->child( 'share', $_ ) ) } @SKILLS;
my $HAVE_SHARE = !grep { !$_->is_dir } values %SHARE;

# A File::ShareDir that fails the way an uninstalled dist makes it fail, ahead
# of the real one in the child's @INC. Cheaper and far more reliable than
# arranging for App-karr not to be installed on the machine running the tests:
# here it usually is, which is exactly why this path needs forcing to be seen
# at all.
sub stub_sharedir_lib {
    my $lib = path( tempdir( CLEANUP => 1 ) );
    $lib->child('File')->mkpath;
    $lib->child('File/ShareDir.pm')->spew_utf8( <<'PERL' );
package File::ShareDir;
sub dist_dir { die "Failed to find share dir for dist 'App-karr'\n" }
1;
PERL
    return $lib;
}

# Raw bytes on both sides: the child writes UTF-8 to its stdout, the file holds
# UTF-8, and comparing them undecoded keeps this check about which file was
# found rather than about encoding (t/146 owns that).
sub run_karr {
    my ( $cwd, $lib, @args ) = @_;
    my $old_cwd = getcwd();
    chdir $cwd or die "chdir $cwd: $!";
    my $err_fh = gensym;
    my $pid = open3( my $in, my $out_fh, $err_fh,
        $^X, "-I$lib", "-I$ROOT/lib", $BIN, @args );
    close $in;
    binmode $out_fh;
    binmode $err_fh;
    my $out = do { local $/; <$out_fh> };
    my $err = do { local $/; <$err_fh> };
    waitpid( $pid, 0 );
    my $exit = $? >> 8;
    chdir $old_cwd or die "chdir $old_cwd: $!";
    return { stdout => $out, stderr => $err, exit => $exit };
}

# Every shipped file of one skill in this checkout, relative to its directory.
sub shipped_in_checkout {
    my ($share) = @_;
    my @rel;
    $share->visit(
        sub { my ($p) = @_; push @rel, $p->relative($share)->stringify if $p->is_file && $p =~ /\.md\z/ },
        { recurse => 1 },
    );
    return sort @rel;
}

subtest 'karr skill show through the real CLI, with nothing installed' => sub {
    plan skip_all => "share/ skill directories not found - not a source checkout"
        unless $HAVE_SHARE;

    # Run from somewhere else entirely: the fallback has to find the tree the
    # code was loaded from, not the directory the user happens to stand in.
    my $elsewhere = tempdir( CLEANUP => 1 );
    my $r = run_karr( $elsewhere, stub_sharedir_lib(), 'skill', 'show' );

    is( $r->{exit}, 0, 'it exits 0' ) or diag "stderr: $r->{stderr}";
    is( $r->{stdout},
        join( "\n", map { $SHARE{$_}->child('SKILL.md')->slurp_raw } @SKILLS ),
        "and prints this checkout's share/*/SKILL.md, both, in order, byte for byte" );

};

subtest 'karr init --claude-skill, with nothing installed' => sub {
    plan skip_all => "share/ skill directories not found - not a source checkout"
        unless $HAVE_SHARE;

    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0
        or plan skip_all => 'git init failed';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
    system( 'git', '-C', $repo, 'config', 'user.name',  'Test User' );

    # A real child from $ROOT/lib, as above: the subject is the fallback of an
    # App::karr loaded from a source tree. In-process it would be whichever one
    # the test loaded -- under `make test` the one in blib/lib, with no share/
    # beside it.
    my $r = run_karr( $repo, stub_sharedir_lib(), 'init', '--claude-skill' );

    is( $r->{exit}, 0, 'it exits 0' ) or diag "stderr: $r->{stderr}";
    like( $r->{stdout}, qr/Installed Claude Code skill/, 'and reports the install' );

    my $refs = 0;
    for my $skill (@SKILLS) {
        my $installed = path($repo)->child( '.claude/skills', $skill );
        ok( $installed->child('SKILL.md')->exists, "$skill is there" ) or next;

        my @shipped = shipped_in_checkout( $SHARE{$skill} );
        $refs += grep { m{^references/} } @shipped;
        for my $rel (@shipped) {
            ok( $installed->child($rel)->exists, "$skill/$rel was installed" ) or next;
            is( $installed->child($rel)->slurp_raw, $SHARE{$skill}->child($rel)->slurp_raw,
                "and it is this checkout's share/$skill/$rel, byte for byte" );
        }
    }
    ok( $refs >= 1, 'this checkout ships at least one references/*.md to compare against' );
};
}

#### from t/84-skill-usage-exit.t ####
{
  package T84;
  use Test::More;

use TestKarr ();

# Ticket #76, the rows that live in App::karr::Cmd::Skill: an invalid value is
# a usage error and must exit 2, not 1 (ADR 0002,
# docs/adr/0002-exit-code-contract.md).
#
# Probed pre-fix on this tree:
#   karr skill bogusaction            -> exit 1, "Unknown action: bogusaction ..."
#   karr skill check --agent bogus    -> exit 1, "Unknown agent: bogus ..."
#
# Neither is reachable by MooX::Options: the action is a positional and
# --agent's value is free-form, so App::karr::Role::ExitCodes' remap of
# option-parse failures never sees them. Both dies are therefore written with
# the leading "Usage:" marker bin/karr's central handler classifies on. When
# Role::ExitCodes gains a usage_error helper (the rest of #76), each becomes a
# one-line swap and this file keeps pinning the observable contract either way.

# In-process runner (t/lib/TestKarr.pm): this file's own run_karr never
# chdirs (there is no repository to isolate -- `skill` needs none), so '.' is
# passed as the cwd, a no-op chdir that matches the un-isolated subprocess
# this used to spawn. KARR_TEST_SUBPROC=1 restores the old open3 path.
sub run_karr {
    my (@argv) = @_;
    return TestKarr::run_karr( '.', @argv );
}

subtest 'an unknown skill action is a usage error' => sub {
    my $rv = run_karr( 'skill', 'bogusaction' );
    is $rv->{exit}, 2, 'exits 2, not 1' or diag "stderr: $rv->{stderr}";
    like $rv->{stderr}, qr/^Usage: karr skill /m, 'stderr opens with the usage line';
    like $rv->{stderr}, qr/\QUnknown action: bogusaction\E/,
        'and names the action it rejected';
    unlike $rv->{stderr}, qr/ at \S+ line \d+/, 'no file:line suffix';
};

subtest 'an unknown --agent value is a usage error' => sub {
    my $rv = run_karr( 'skill', 'check', '--agent', 'bogusagent' );
    is $rv->{exit}, 2, 'exits 2, not 1' or diag "stderr: $rv->{stderr}";
    like $rv->{stderr}, qr/^Usage: karr skill --agent /m, 'stderr opens with the usage line';
    like $rv->{stderr}, qr/\QUnknown agent: bogusagent\E/, 'and names the agent it rejected';
    like $rv->{stderr}, qr/claude-code, codex, cursor/, 'and lists the known agents';
    unlike $rv->{stderr}, qr/ at \S+ line \d+/, 'no file:line suffix';

    # One bad name in a comma list rejects the whole list.
    my $mixed = run_karr( 'skill', 'check', '--agent', 'codex,bogusagent' );
    is $mixed->{exit}, 2, 'a bad name among good ones still exits 2';
};
}

#### from t/136-skill-command-coverage.t ####
{
  package T136;
  use Test::More;

use FindBin;
use Path::Tiny qw( path );

use App::karr::Cmd::Skill;

# t/136-skill-command-coverage.t - every command implemented under
# lib/App/karr/Cmd/*.pm must be mentioned by name in the skill docs that ship
# to users, share/kanban-issues-karr-coordination/ and
# share/kanban-issues-karr-ticket/ (installed into other people's projects by
# `karr skill install` via File::ShareDir).
#
# Since ticket #285 a skill is a directory: a short SKILL.md plus
# references/*.md that an agent reads on demand. A command documented in a
# reference file is documented, so coverage is asserted against the
# concatenation of every shipped *.md of every shipped skill -- the same walk
# `karr skill install` does -- not against SKILL.md alone, which now
# deliberately names only the everyday commands.
#
# t/62-skill-doc-sync.t already keeps each share/<skill>/ and the repo's own
# .claude/skills/<skill>/ byte-identical (barring
# frontmatter), so asserting coverage against either copy covers both without
# duplicating that check here. This one checks share/ specifically: it is the
# copy that actually reaches users, and unlike .claude/ (repo-only, absent
# from a `dzil build` tree) it is present in both a plain source checkout and
# a built dist, so the check runs sharp in more places instead of skipping.
# A subtest, so that the skip below skips this part only.
subtest 'every command is mentioned in the shipped skills' => sub {
  my $repo_root  = path($FindBin::Bin)->parent;
  my @skill_dirs = map { $repo_root->child( 'share', $_ ) } App::karr::Cmd::Skill->_skill_names;
  my $cmd_dir    = $repo_root->child(qw( lib App karr Cmd ));

  # Neither dir ships outside a full source checkout in a way this test can
  # rely on (e.g. an installed-only tree without lib/ or share/ sitting next to
  # t/), so skip cleanly there rather than fail. Both are present in this repo
  # checkout and in a `dzil build` tree, so this runs sharp in both.
  plan skip_all => "@skill_dirs and/or $cmd_dir not found - skipping command-coverage check outside a full source checkout"
    if grep { !$_->is_dir } @skill_dirs, $cmd_dir;

  # MooX::Cmd derives a command's dispatch name from its class basename by
  # lowercasing it whole (App::karr::Cmd::AgentName => "agentname"); App::karr
  # separately registers the dashed spelling users actually type (agent-name,
  # set-refs, get-refs) as extra aliases in a %COMMAND_ALIASES table private to
  # lib/App/karr.pm. Hardcoding a second copy of that table here would only
  # catch drift in the three names it already lists, and silently miss the
  # next two-word command someone adds. Deriving the dashed form generally --
  # split the class basename on capitalised-letter boundaries, lowercase, join
  # with '-' -- covers any future name the same way it covers the current
  # ones: AgentName => agent-name, SetRefs => set-refs, Show => show, ...
  sub class_to_command_name {
    my ($basename) = @_;
    my @words = $basename =~ /([A-Z][a-z0-9]*)/g;
    return lc join '-', @words;
  }

  my @cmd_files = sort map { $_->basename(qr/\.pm\z/) } $cmd_dir->children(qr/\.pm\z/);

  cmp_ok(scalar @cmd_files, '>', 0, "found command modules under $cmd_dir");

  # Every shipped *.md, walked the way App::karr::Role::SkillFile::_skill_files
  # walks it, so a reference file added later is covered without this test
  # being told about it.
  my @shipped;
  for my $skill_dir (@skill_dirs) {
    my @in_skill;
    $skill_dir->visit(
      sub { my ($p) = @_; push @in_skill, $p if $p->is_file && $p =~ /\.md\z/ },
      { recurse => 1 },
    );
    ok( ( grep { $_->basename eq 'SKILL.md' } @in_skill ), "$skill_dir/SKILL.md is among the shipped files" );
    push @shipped, sort @in_skill;
  }
  cmp_ok( scalar( grep { $_->parent->basename eq 'references' } @shipped ), '>', 0,
    'and so is at least one references/*.md -- the walk really recurses' );

  my $skill_text = join "\n", map { $_->slurp_utf8 } @shipped;

  for my $basename (@cmd_files) {
    my $command = class_to_command_name($basename);
    my $found = $skill_text =~ /\b\Q$command\E\b/;
    ok($found, "the shipped skills mention '$command' (App::karr::Cmd::$basename)")
      or diag("lib/App/karr/Cmd/$basename.pm implements '$command' but that name does not appear in any *.md under @skill_dirs - document it there (and in the matching .claude/skills/ directory, kept in sync by t/62-skill-doc-sync.t)");
  }
};
}

done_testing;
