#!/usr/bin/env perl
# Merged (k402) from the files named at each block; every block has its own
# package, and what it sets in the environment ends with it.
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
use TestKarr ();    # its exit override has to precede any App::karr module
require_git_c();

##############################################################################
# t/146-init-skill-write-in-place.t
{
package P_146_init_skill_write_in_place;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestEnv;    # k370: child karr processes load the test sandbox guard
use TestInode qw( is_ino isnt_ino );
use File::Temp qw( tempdir );
use Cwd qw( abs_path getcwd );
use IPC::Open3 qw( open3 );
use Symbol qw( gensym );
use Path::Tiny qw( path );

use App::karr::Cmd::Init;
use App::karr::Cmd::Skill;

# Ticket #145: the half of ticket #142 that was left standing one command over.
#
# `karr init --claude-skill` installs .claude/skills/kanban-issues-karr-ticket/SKILL.md -- the very
# file `karr skill install --agent claude-code` installs -- and did it with the
# spew_utf8 that #142 removed from Cmd::Skill. spew_utf8 writes a temp file and
# renames it over the target, so the path comes back on a *new* inode. A
# SKILL.md is usually one link of a manage-skills hardlink chain (one inode
# behind the same relative path in dozens of checkouts), so the rename breaks
# this project out of the chain: it gets the new text, every other project keeps
# the old inode with the old text, link count silently down by one.
#
# What is pinned here is the property the other projects care about -- after an
# install, the target path is still the inode it was -- plus the fact that
# there is now one implementation of that rule rather than a copy per command,
# which is how the first copy came to drift.

my $ROOT = abs_path('.');
my $BIN  = "$ROOT/bin/karr";

# Non-ASCII on purpose: the in-place write must keep the single UTF-8 encode
# spew_utf8 did (App::karr::Encoding: files are character-level, nothing may
# encode on top). Spelled with \x{} so this file needs no source encoding.
my $OLD = "# karr skill \x{2014} old\n";
my $NEW = "# karr skill \x{2014} new\n\nBl\x{00f6}cke \x{2026} \x{00fc}ml\x{00e4}ute\n";
# Since #285 the skill ships references/*.md beside SKILL.md. One such file,
# to pin that init carries it along without touching SKILL.md's inode.
my $REF = "# reference \x{2014} Bl\x{00f6}cke\n";

# (dev, inode, link count) of a path, without following the last symlink.
sub ident {
    my ($path) = @_;
    my @st = stat "$path" or return;
    return { dev => $st[0], ino => $st[1], nlink => $st[3] };
}

# A project root whose .claude/skills/kanban-issues-karr-ticket/SKILL.md is already hardlinked to a
# second path, i.e. the manage-skills situation this ticket is about.
sub chained_install {
    my ( $root, $content ) = @_;
    my $installed = path($root)->child('.claude/skills/kanban-issues-karr-ticket/SKILL.md');
    $installed->parent->mkpath;
    $installed->spew_utf8($content);
    my $elsewhere = path($root)->child('elsewhere/SKILL.md');
    $elsewhere->parent->mkpath;
    link( "$installed", "$elsewhere" ) or return;
    return ( $installed, $elsewhere );
}

# Every *.md under $src, copied to the same relative path under $dst.
sub copy_skill_dir {
    my ( $src, $dst ) = @_;
    $src->visit(
        sub {
            my ($p) = @_;
            return unless $p->is_file;
            my $target = $dst->child( $p->relative($src) );
            $target->parent->mkpath;
            $p->copy($target);
        },
        { recurse => 1 },
    );
}

# Run _install_claude_skill against a share dir we control, holding both
# skills App::karr::Role::SkillFile lists (_skill_names) -- the content these
# subtests plant for kanban-issues-karr-ticket, plus this checkout's real
# kanban-issues-karr-coordination copied in verbatim. The fake share has to be
# self-contained: leaving the coordination skill out of it relies on
# _skill_source_dir's fallback to the checkout share/ next to the loaded
# module's own path (%INC), which only resolves under `prove -l`, where
# share/ sits beside lib/ -- under `make test` the module loads from
# blib/lib, nothing sits beside that, and the lookup for the skill these
# subtests never look at died anyway (k319). With its "Installed ..." line and
# any warnings captured rather than dumped into the TAP stream.
sub install_into {
    my ( $root, $content ) = @_;
    # The #285 layout: a directory with SKILL.md and references/ under it.
    my $share = path( tempdir( CLEANUP => 1 ) );
    my $skill = $share->child('kanban-issues-karr-ticket');
    $skill->child('references')->mkpath;
    $skill->child('SKILL.md')->spew_utf8($content);
    $skill->child('references/extra.md')->spew_utf8($REF);
    copy_skill_dir( path($ROOT)->child('share/kanban-issues-karr-coordination'),
                     $share->child('kanban-issues-karr-coordination') );

    require File::ShareDir;
    no warnings 'redefine';
    local *File::ShareDir::dist_dir = sub { return "$share" };

    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, $_[0] };

    my $out = '';
    my $err = do {
        open my $fh, '>', \$out or die "open scalar: $!";
        local *STDOUT = $fh;
        local $@;
        # Handed the files execute looks up before its first write (k316).
        eval {
            my $init    = App::karr::Cmd::Init->new;
            my %shipped = map { ( $_ => { $init->_skill_files($_) } ) } $init->_skill_names;
            $init->_install_claude_skill( path($root), \%shipped );
            1;
        };
        $@;
    };
    return { stdout => $out, error => $err, warnings => \@warnings };
}

subtest 'init and skill write through one implementation, not a copy each' => sub {
    # The copy is the actual defect: #142 fixed the rule in Cmd::Skill and
    # Cmd::Init kept its own spew_utf8 for another three days. If someone
    # re-inlines a private _write_skill into either command, this fails.
    ok( App::karr::Cmd::Init->does('App::karr::Role::SkillFile'),
        'karr init composes the shared skill-writing role' );
    ok( App::karr::Cmd::Skill->does('App::karr::Role::SkillFile'),
        'karr skill composes it too' );
    is( App::karr::Cmd::Init->can('_write_skill'),
        App::karr::Cmd::Skill->can('_write_skill'),
        'and both reach the same code, so the rule cannot be fixed in one of them only' );
};

subtest 'init keeps the inode, so every link in the chain updates' => sub {
    my $dir = tempdir( CLEANUP => 1 );
    my ( $installed, $elsewhere ) = chained_install( $dir, $OLD );
    plan skip_all => 'filesystem does not support hardlinks' unless $installed;

    my $before = ident($installed);
    my $r = install_into( $dir, $NEW );
    is( $r->{error}, '', 'the install succeeds' );

    my $after = ident($installed);
    is( $after->{dev}, $before->{dev}, 'same device' );
    is_ino( $after->{ino}, $before->{ino}, 'same inode: the write went through the existing file' );
    is( $after->{nlink}, 2, 'link count is untouched' );
    is_ino( ident($elsewhere)->{ino}, $before->{ino}, 'the second path is still that same inode' );

    is( $installed->slurp_utf8, $NEW, 'the installed path has the new skill' );
    is( $elsewhere->slurp_utf8, $NEW, 'and so does every other project on the chain' );

    my $reference = $installed->sibling('references/extra.md');
    ok( $reference->exists, 'the reference beside it was installed too (#285)' );
    is( $reference->slurp_utf8, $REF, 'with the shipped content' );

    like( $r->{stdout}, qr/Installed Claude Code skill/, 'and it still says so' );
    is( scalar( @{ $r->{warnings} } ), 0, 'an in-place write says nothing' )
        or diag "warnings emitted: @{ $r->{warnings} }";

    # Truncation, not overwrite-in-front: a shorter skill must not leave a tail
    # of the previous one behind.
    install_into( $dir, "short\n" );
    is( $elsewhere->slurp_utf8, "short\n", 'a shorter install truncates rather than overwriting in place' );
    is_ino( ident($installed)->{ino}, $before->{ino}, 'still the same inode afterwards' );
};

subtest 'a missing reference is added while SKILL.md keeps its inode' => sub {
    # SKILL.md installed and current, the reference not there: what a project
    # that installed before #285 looks like. init writes the reference and
    # leaves SKILL.md -- inode, links and text -- exactly as it was.
    my $dir = tempdir( CLEANUP => 1 );
    my ( $installed, $elsewhere ) = chained_install( $dir, $NEW );
    plan skip_all => 'filesystem does not support hardlinks' unless $installed;
    my $reference = $installed->sibling('references/extra.md');
    ok( !$reference->exists, 'no reference to begin with' );

    my $before = ident($installed);
    my $r = install_into( $dir, $NEW );
    is( $r->{error}, '', 'the install succeeds' );

    ok( $reference->exists, 'the reference was added' );
    is( $reference->slurp_utf8, $REF, 'with the shipped content' );
    is_ino( ident($installed)->{ino}, $before->{ino}, 'and SKILL.md kept its inode' );
    is( ident($installed)->{nlink}, 2, 'with both links' );
    is( $elsewhere->slurp_utf8, $NEW, 'the chain still reads the same skill' );
};

subtest 'a project without .claude yet still gets the skill installed' => sub {
    my $dir = tempdir( CLEANUP => 1 );
    my $installed = path($dir)->child('.claude/skills/kanban-issues-karr-ticket/SKILL.md');
    ok( !$installed->exists, 'nothing there to begin with' );

    my $r = install_into( $dir, $NEW );
    is( $r->{error}, '', 'the install succeeds' );

    ok( $installed->exists, 'the file was created' );
    is( $installed->slurp_utf8, $NEW, 'with the right content' );
    is( ident($installed)->{nlink}, 1, 'one link, as a fresh file should have' );
    is( $installed->sibling('references/extra.md')->slurp_utf8, $REF,
        'and references/ was created beside it with the shipped reference' );
};

subtest 'a read-only installed skill is still updated, and a broken chain is reported' => sub {
    plan skip_all => 'running as root: a read-only file is still writable'
        if $> == 0;

    my $dir = tempdir( CLEANUP => 1 );
    my ( $installed, $elsewhere ) = chained_install( $dir, $OLD );
    plan skip_all => 'filesystem does not support hardlinks' unless $installed;
    chmod 0444, "$installed" or plan skip_all => "cannot chmod the target: $!";
    plan skip_all => 'the target is writable despite mode 0444' if -w "$installed";

    my $before = ident($installed);
    my $r = install_into( $dir, $NEW );
    chmod 0644, "$installed", "$elsewhere";

    # Before the fix this case worked (the rename only needs a writable
    # directory), so it keeps working -- but it is the one path where the chain
    # cannot survive, and that is said out loud rather than done quietly.
    is( $r->{error}, '', 'the install still succeeds' );
    is( $installed->slurp_utf8, $NEW, 'the read-only target was updated, as it was before' );
    isnt_ino( ident($installed)->{ino}, $before->{ino}, 'by replacement: in-place was impossible here' );
    is( $elsewhere->slurp_utf8, $OLD, 'so the other link is left on the old content' );

    is( scalar( @{ $r->{warnings} } ), 1, 'exactly one warning' )
        or diag "warnings emitted: @{ $r->{warnings} }";
    like( $r->{warnings}[0], qr/could not be written in place/, 'it says the write was not in place' );
    like( $r->{warnings}[0], qr/hardlink/, 'and that a hardlink is affected' );
    unlike( $r->{warnings}[0], qr/ at \S+ line \d+/, 'no karr source location in it' )
        or diag "warning was: $r->{warnings}[0]";
};

subtest 'an unwritable .claude is still the one-line error of ticket #77' => sub {
    plan skip_all => 'running as root: an unwritable directory is still writable'
        if $> == 0;

    # t/120-error-message-sweep.t pins this end to end; repeated here because
    # routing the write through the shared role is exactly the change that could
    # have swapped this message for the role's own "Could not write ...".
    my $dir    = tempdir( CLEANUP => 1 );
    my $claude = path($dir)->child('.claude');
    $claude->mkpath;
    chmod 0500, "$claude" or plan skip_all => "cannot chmod the directory: $!";

    my $r = install_into( $dir, $NEW );
    chmod 0700, "$claude";

    like( $r->{error}, qr/^Could not create /, 'the directory is what karr could not make' );
    like( $r->{error}, qr/Permission denied/,  'with the reason from the OS' );
    unlike( $r->{error}, qr/ at \S+ line \d+/, 'and no source location' )
        or diag "error was: $r->{error}";
    my @lines = split /\n/, $r->{error};
    is( scalar(@lines), 1, 'exactly one line' ) or diag "error was: $r->{error}";
};

subtest 'karr init --claude-skill through the real CLI keeps the inode' => sub {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0
        or plan skip_all => 'git init failed';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
    system( 'git', '-C', $repo, 'config', 'user.name',  'Test User' );

    my ( $installed, $elsewhere ) = chained_install( $repo, $OLD );
    plan skip_all => 'filesystem does not support hardlinks' unless $installed;

    # A share dir of our own, ahead of everything else in @INC, so the child
    # reads a skill we control rather than an installed App::karr's (the t/65-skill-show-utf8.t block has
    # the long version of why this matters).
    my $share_lib = path( tempdir( CLEANUP => 1 ) );
    my $share_dir = $share_lib->child(qw( auto share dist App-karr kanban-issues-karr-ticket ));
    $share_dir->child('references')->mkpath;
    $share_dir->child('SKILL.md')->spew_utf8($NEW);
    $share_dir->child('references/extra.md')->spew_utf8($REF);

    my $before = ident($installed);

    my $old_cwd = getcwd();
    chdir $repo or die "chdir $repo: $!";
    my $err_fh = gensym;
    my $pid = open3( my $in, my $out_fh, $err_fh,
        $^X, "-I$share_lib", "-I$ROOT/lib", $BIN, 'init', '--claude-skill' );
    close $in;
    my $out = do { local $/; <$out_fh> };
    my $err = do { local $/; <$err_fh> };
    waitpid( $pid, 0 );
    my $exit = $? >> 8;
    chdir $old_cwd or die "chdir $old_cwd: $!";

    is( $exit, 0, 'karr init --claude-skill exits 0' ) or diag "stderr: $err";
    like( $out, qr/Installed Claude Code skill/, 'and reports the install' );
    is_ino( ident($installed)->{ino}, $before->{ino}, 'it wrote through the existing inode' );
    is( ident($installed)->{nlink}, 2, 'the chain still has both links' );
    is( $installed->slurp_utf8, $NEW, 'the project got the new skill' );
    is( $elsewhere->slurp_utf8, $NEW, 'and so did every other project on the chain' );
    is( $installed->sibling('references/extra.md')->slurp_utf8, $REF,
        'and the reference landed beside it (#285)' );
};
}

##############################################################################
# t/316-init-skill-lookup-failure.t
{
package P_316_init_skill_lookup_failure;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use Path::Tiny qw( path );

# Loaded here, before anything below localizes $INC{$ANCHOR}: a key that is
# already in %INC is never loaded again, so localizing it for a role nobody
# had loaded yet would stop the role from ever compiling in this process.
use App::karr::Cmd::Init;
use App::karr::Cmd::Skill;
use File::ShareDir ();

# Ticket k316. `karr init --claude-skill` created .claude/skills/NAME/ before
# it asked App::karr::Role::SkillFile for the shipped files of NAME, one skill
# at a time, and all of that after the board refs were written. When the lookup
# failed -- an install whose share dir is missing, like the single binary
# before k308 packed share/ into it -- the user was left with an initialized
# board, an empty skill directory (or one skill written and the next one
# empty) and exit 1; and running the same command again, once the install was
# fixed, only said "Board already exists".
#
#   $ karr init --claude-skill      # share dir not found
#   Initialized karr board in refs/karr/
#   Could not find kanban-issues-karr-coordination/SKILL.md. Is App::karr properly installed?
#   $ ls .claude/skills
#   kanban-issues-karr-coordination        # empty
#
# Now every shipped file of every skill is resolved before init writes
# anything at all, so a failed lookup leaves the repository as it found it --
# no board refs, no .claude -- with the same message
# and the same exit 1, and the retry works. `karr skill install` and `update`
# already resolved the whole set before their first write; the last subtests
# pin that, so it cannot regress into the ordering init had.
#
# Everything runs in File::Temp repositories and directories, against share
# dirs of this file's own making, never against the developer's tree or board.

my $ANCHOR = 'App/karr/Role/SkillFile.pm';
my @PAIR   = qw( kanban-issues-karr-coordination kanban-issues-karr-ticket );

my %SHIPPED = (
    'kanban-issues-karr-coordination' => {
        'SKILL.md'            => "---\nname: kanban-issues-karr-coordination\n---\n# board \x{2014} all of it\n",
        'references/cards.md' => "# cards \x{2026}\n",
    },
    'kanban-issues-karr-ticket' => {
        'SKILL.md' => "---\nname: kanban-issues-karr-ticket\n---\n# one card \x{2014} yours\n",
    },
);

# A checkout without share/: the development fallback climbs from the role's
# file in %INC to the tree around lib/ and finds nothing there.
my $BARE = path( tempdir( CLEANUP => 1 ) );

# Runs $code with the skill lookup answering only for @found: File::ShareDir
# reports a share dir holding just those skills (or fails outright when there
# are none), and the checkout fallback behind it has no share/ at all.
sub with_lookup {
    my ( $found, $code ) = @_;
    my $share = path( tempdir( CLEANUP => 1 ) );
    for my $name (@$found) {
        for my $rel ( sort keys %{ $SHIPPED{$name} } ) {
            my $file = $share->child( $name, $rel );
            $file->parent->mkpath;
            $file->spew_utf8( $SHIPPED{$name}{$rel} );
        }
    }

    no warnings 'redefine';
    local *File::ShareDir::dist_dir = @$found
        ? sub { "$share" }
        : sub { die "Failed to find share dir for dist 'App-karr'\n" };
    local $INC{$ANCHOR} = $BARE->child( 'lib', $ANCHOR )->stringify;
    return $code->();
}

sub new_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die 'git init failed';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
    system( 'git', '-C', $repo, 'config', 'user.name',  'Test User' );
    return $repo;
}

sub board_refs {
    my ($repo) = @_;
    return grep { length } split /\n/,
        `git -C '$repo' for-each-ref --format='%(refname)' refs/karr/`;
}

sub children {
    my ($dir) = @_;
    return [] unless $dir->is_dir;
    return [ sort map { $_->basename } $dir->children ];
}

# The failure itself is what it always was: the lookup's own line, exit 1
# (a runtime failure, ADR 0002), and no karr source location.
sub failed_like {
    my ( $r, $missing, $label ) = @_;
    is( $r->{exit}, 1, "$label: exits 1" ) or diag "stderr: $r->{stderr}";
    like( $r->{stderr},
        qr{^Could not find \Q$missing\E/SKILL\.md\. Is App::karr properly installed\?$}m,
        "$label: names the skill it could not find" );
    unlike( $r->{stderr}, qr/ at \S+ line \d+/, "$label: no source location" );
}

subtest 'init --claude-skill with no skill to be found leaves the repository as it was' => sub {
    my $repo = new_repo();

    my $r = with_lookup( [], sub { run_karr( $repo, 'init', '--claude-skill' ) } );
    failed_like( $r, $PAIR[0], 'init' );

    ok( !path($repo)->child('.claude')->exists, 'no .claude was created' )
        or diag 'left behind: ' . join ', ', map { "$_" }
            path($repo)->child('.claude')->children;
    is_deeply( [ board_refs($repo) ], [], 'and no board refs were written' );
    ok( !path($repo)->child('.gitignore')->exists, 'nor any .gitignore entry' );
    unlike( $r->{stdout}, qr/Initialized/, 'so init does not claim a board it did not make' );

    # Nothing half-done is left to trip over: once the install can find its
    # skills, the very same command goes through.
    my $retry = with_lookup( \@PAIR, sub { run_karr( $repo, 'init', '--claude-skill' ) } );
    is( $retry->{exit}, 0, 'the retry succeeds' ) or diag "stderr: $retry->{stderr}";
    like( $retry->{stdout}, qr/Initialized karr board/, 'and initializes the board' );
    for my $name (@PAIR) {
        for my $rel ( sort keys %{ $SHIPPED{$name} } ) {
            my $file = path($repo)->child( '.claude/skills', $name, $rel );
            ok( $file->exists, "retry: $name/$rel was installed" ) or next;
            is( $file->slurp_utf8, $SHIPPED{$name}{$rel}, "retry: $name/$rel has the shipped content" );
        }
    }
};

subtest 'init --claude-skill with one skill found and the other not writes neither' => sub {
    my $repo = new_repo();

    my $r = with_lookup( [ $PAIR[0] ], sub { run_karr( $repo, 'init', '--claude-skill' ) } );
    failed_like( $r, $PAIR[1], 'init' );

    ok( !path($repo)->child('.claude')->exists,
        "no .claude was created -- not even $PAIR[0], which was found" )
        or diag 'left behind: ' . join ', ', @{ children( path($repo)->child('.claude/skills') ) };
    is_deeply( [ board_refs($repo) ], [], 'and no board refs were written' );
};

subtest 'init --claude-skill into an existing .claude/skills adds no directory to it' => sub {
    my $repo = new_repo();
    my $base = path($repo)->child('.claude/skills');
    $base->child('some-other-skill')->mkpath;
    $base->child('some-other-skill/SKILL.md')->spew_utf8("# not karr's\n");
    $base->child('kanban-issues-karr-cli')->mkpath;
    $base->child('kanban-issues-karr-cli/SKILL.md')->spew_utf8("# the retired skill\n");
    my $before = children($base);

    my $r = with_lookup( [], sub { run_karr( $repo, 'init', '--claude-skill' ) } );
    failed_like( $r, $PAIR[0], 'init' );

    is_deeply( children($base), $before,
        '.claude/skills holds what it held: no new skill directory, the retired one not removed' );
    is( $base->child('kanban-issues-karr-cli/SKILL.md')->slurp_utf8, "# the retired skill\n",
        'the retired skill is untouched' );
};

subtest 'karr skill install resolves every skill before it writes one' => sub {
    for my $found ( [], [ $PAIR[0] ] ) {
        my $label   = @$found ? 'one skill found' : 'none found';
        my $missing = @$found ? $PAIR[1] : $PAIR[0];
        my $dir     = path( tempdir( CLEANUP => 1 ) );

        my $r = with_lookup( $found,
            sub { run_karr( $dir, 'skill', 'install', '--agent', 'claude-code' ) } );
        failed_like( $r, $missing, "install, $label" );
        ok( !$dir->child('.claude')->exists, "install, $label: no .claude was created" )
            or diag 'left behind: ' . join ', ', @{ children( $dir->child('.claude/skills') ) };
    }
};

subtest 'karr skill update resolves every skill before it writes one' => sub {
    my $dir  = path( tempdir( CLEANUP => 1 ) );
    my $base = $dir->child('.claude/skills');
    $base->child('kanban-issues-karr-cli')->mkpath;
    $base->child('kanban-issues-karr-cli/SKILL.md')->spew_utf8("# the retired skill\n");

    my $r = with_lookup( [ $PAIR[0] ],
        sub { run_karr( $dir, 'skill', 'update', '--agent', 'claude-code' ) } );
    failed_like( $r, $PAIR[1], 'update' );
    is_deeply( children($base), ['kanban-issues-karr-cli'],
        'update wrote no skill directory and removed nothing' );
};
}

##############################################################################
# t/65-skill-show-utf8.t
{
package P_65_skill_show_utf8;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use Cwd qw( abs_path getcwd );
use IPC::Open3 qw( open3 );
use Symbol qw( gensym );
use Path::Tiny qw( path );
use Encode qw( encode_utf8 decode FB_CROAK LEAVE_SRC );

use App::karr::Cmd::Skill;

# The bundled SKILL.md is real Markdown prose and legitimately contains
# non-ASCII (em dashes, ellipses, umlauts). _skill_content hands it back
# decoded (slurp_utf8), so exactly one encode must happen between there and the
# terminal. Since #285 a skill ships as a directory (SKILL.md plus
# references/), and `karr skill show NAME` prints that skill's SKILL.md alone;
# the share dirs below hold that layout for kanban-issues-karr-ticket, and the
# in-process runs name it, so they print the planted text and nothing else.
#
# Ticket #33 put that encode inside the command, because the rest of the CLI
# handed raw octets to print and a UTF-8 layer on STDOUT would have
# double-encoded them. Ticket #53 moved the boundary: F<bin/karr> now installs
# the layer (App::karr::Encoding::enable_std_utf8) and every command prints
# characters, so the encode in the command became the double encode #33 was
# avoiding and was removed. This file pins the property both fixes were after --
# stdout carries singly-encoded UTF-8 -- rather than either implementation of
# it, so it stays honest across the move.
#
# Written with \x{} escapes so the expectation does not depend on the source
# encoding of this test file.
my $SKILL_TEXT = "# karr \x{2014} skill\n\nBl\x{00f6}cke \x{2026} \x{00fc}ml\x{00e4}ute\n";

my $ROOT = abs_path('.');
my $BIN  = "$ROOT/bin/karr";

my $SKILL = 'kanban-issues-karr-ticket';

# A share dir whose kanban-issues-karr-ticket/SKILL.md holds $SKILL_TEXT.
sub share_dir_with_skill {
    my $dir  = path( tempdir( CLEANUP => 1 ) );
    my $file = $dir->child("$SKILL/SKILL.md");
    $file->parent->mkpath;
    $file->spew_utf8($SKILL_TEXT);
    return "$dir";
}

sub run_skill_show {
    my ($share_dir) = @_;

    require File::ShareDir;
    no warnings 'redefine';
    local *File::ShareDir::dist_dir = sub { return $share_dir };

    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, $_[0] };

    # The same layer F<bin/karr> puts on the real STDOUT. Reopening STDOUT drops
    # whatever layers the script installed, so an in-process capture has to
    # restore it or it is not capturing what the CLI would emit.
    open my $capture, '>:encoding(UTF-8)', \my $out
        or die "cannot open in-memory handle: $!";
    my $prev = select $capture;
    my $ok   = eval { App::karr::Cmd::Skill->new->execute( [ 'show', $SKILL ], [] ); 1 };
    my $err  = $@;
    select $prev;
    close $capture;

    die $err unless $ok;
    return ( $out, \@warnings );
}

subtest 'skill show prints UTF-8 bytes without a wide character warning' => sub {
    my $dir = share_dir_with_skill();

    my ( $out, $warnings ) = run_skill_show($dir);

    my @wide = grep { /Wide character/ } @$warnings;
    is( scalar(@wide), 0, 'no "Wide character in print" warning' )
        or diag "warnings emitted: @$warnings";
    is( scalar(@$warnings), 0, 'no warnings at all' )
        or diag "warnings emitted: @$warnings";

    is( $out, encode_utf8($SKILL_TEXT), 'stdout carries the correctly encoded UTF-8 bytes' );
    ok( !utf8::is_utf8($out) || $out !~ /[^\x00-\xff]/,
        'nothing wider than a byte reached the output handle' );

    # The failure mode the removed encode_utf8 would now produce: bytes that are
    # still valid UTF-8, but decode to the mojibake of the real text rather than
    # to the text.
    my $decoded = eval { decode( 'UTF-8', $out, FB_CROAK | LEAVE_SRC ) };
    is( $decoded, $SKILL_TEXT, 'decoding the output once gives the text back (encoded exactly once)' );
    isnt( $out, encode_utf8( encode_utf8($SKILL_TEXT) ), 'output is not double-encoded' );
};

subtest '_skill_content stays decoded so check/update comparisons keep working' => sub {
    # Guards the tempting wrong fix of slurping raw: that would silence the
    # warning but make _check/_update compare bytes against slurp_utf8 text
    # (always "outdated") and make _install spew_utf8 a double-encoded file.
    my $dir = share_dir_with_skill();

    require File::ShareDir;
    no warnings 'redefine';
    local *File::ShareDir::dist_dir = sub { return $dir };

    my $content = App::karr::Cmd::Skill->new->_skill_content($SKILL);

    is( $content, $SKILL_TEXT, '_skill_content returns decoded characters' );
    is( length($content), length($SKILL_TEXT), 'character length matches (not byte-inflated)' );
};

subtest 'karr skill show through the real CLI emits the bundled file verbatim' => sub {
    my $bundled = path($ROOT)->child("share/$SKILL/SKILL.md");
    plan skip_all => "no share/$SKILL/SKILL.md in this checkout" unless $bundled->exists;

    my $raw = do {
        open my $fh, '<:raw', "$bundled" or die "open $bundled: $!";
        local $/;
        <$fh>;
    };
    ok( $raw =~ /[\x80-\xff]/, 'the bundled skill really does contain non-ASCII bytes' );

    # Hand the child a share dir of our own, ahead of everything else in @INC.
    #
    # _skill_content asks File::ShareDir for the *installed* dist first and only
    # falls back to the checkout, so on a machine with App::karr installed this
    # compared `karr skill show`'s output against a file the child never read.
    # It passed only for as long as the installed copy happened to be
    # byte-identical to the checkout -- i.e. it broke on any edit to the
    # shipped SKILL.md, reporting it as an encoding bug. dist_dir resolves
    # auto/share/dist/<dist> against @INC in order, so a -I in front of the rest
    # pins it deterministically.
    my $share_lib = path( tempdir( CLEANUP => 1 ) );
    my $share_dir = $share_lib->child( qw( auto share dist App-karr ), $SKILL );
    $share_dir->mkpath;
    $bundled->copy( $share_dir->child('SKILL.md') );

    my $err_fh = gensym;
    my $pid = open3( my $in, my $out_fh, $err_fh,
        $^X, "-I$share_lib", "-I$ROOT/lib", $BIN, 'skill', 'show', $SKILL );
    close $in;
    binmode $out_fh;
    my $stdout = do { local $/; <$out_fh> };
    my $stderr = do { local $/; <$err_fh> };
    waitpid( $pid, 0 );
    my $exit = $? >> 8;

    is( $exit, 0, 'karr skill show exits 0' ) or diag $stderr;
    is( $stdout, $raw, 'stdout is byte-identical to the bundled file' );
    unlike( $stderr, qr/Wide character/, 'no wide-character warning on the CLI path' );
};
}

done_testing;
