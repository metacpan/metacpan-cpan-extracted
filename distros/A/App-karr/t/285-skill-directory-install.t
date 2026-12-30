#!/usr/bin/env perl
# Writing the bundled skill into a project: the directory set (k285), the
# retired skill (k302), every file written in place (k142, once t/144) and
# --dir refused (k226). Each was a file of its own (k402).
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit ();    # each git part skips itself; the rest runs without git

#### from t/285-skill-directory-install.t ####
{
  package T285;
  use Test::More;

use TestEnv;    # k370: child karr processes load the test sandbox guard
use TestKarr ();
use Config ();
use File::Temp qw( tempdir );
use Cwd qw( abs_path getcwd );
use Path::Tiny qw( path );
use JSON::MaybeXS qw( decode_json );

# Ticket #285: the bundled skill is a directory, not a file.
#
# kanban-issues-karr-cli/SKILL.md had grown to 666 lines / 30 KB and was
# loaded whole on every trigger, so it was split: a short SKILL.md that names
# the everyday commands and a table of which references/*.md to read when,
# plus those references. share/claude-skill.md became
# share/kanban-issues-karr-cli/ with SKILL.md and references/*.md under it,
# and `karr skill install/check/update` and `karr init --claude-skill` have
# to ship the whole directory -- every file, each written in place (the k142 part
# below and t/146 own the inode property; the k285 part owns the set).
#
# The contract pinned here, against a shipped set this file controls:
#   install  writes SKILL.md and every reference; "already installed" is
#            keyed on SKILL.md alone; --force rewrites everything; the
#            reported path is still the absolute SKILL.md.
#   check    is `outdated` (exit 1) when any shipped file is missing from the
#            target or differs from it; `not installed` when SKILL.md is
#            absent, whatever else is there.
#   update   rewrites exactly the missing/differing files, in place, and
#            leaves files the target has that are not shipped alone.
#   init --claude-skill writes the same set.
#
# Since kanban-issues-karr-cli was split into kanban-issues-karr-coordination
# (SKILL.md plus references/) and kanban-issues-karr-ticket (SKILL.md only),
# the directory contract holds per skill. It is pinned here on the
# coordination skill, the one with references; the ticket skill is planted
# too, so every run reads a set this file controls, and is checked where the
# whole pair matters. The k302 part below owns the retired directory's removal.
#
# Everything runs in File::Temp directories against a share dir of this
# file's own making (ahead of @INC so File::ShareDir resolves to it,
# the t/146 trick), never against the developer's tree or the real share/.

my $ROOT = abs_path('.');

# Non-ASCII on purpose: the round trip has to stay character-level in every
# file, not only SKILL.md. Spelled with \x{} so this file needs no source
# encoding.
my %SHIPPED = (
    'SKILL.md'              => "---\nname: kanban-issues-karr-coordination\n---\n# karr \x{2014} entry point\n",
    'references/cards.md'   => "# cards \x{2014} Bl\x{00f6}cke\n",
    'references/queries.md' => "# queries \x{2026}\n",
);
my %TICKET = (
    'SKILL.md' => "---\nname: kanban-issues-karr-ticket\n---\n# karr \x{2014} one card\n",
);

# A lib dir whose auto/share/dist/App-karr/ holds the shipped sets above, to
# go in front of @INC in every run below.
my $SHARE_LIB = path( tempdir( CLEANUP => 1 ) );
{
    my %sets = ( 'kanban-issues-karr-coordination' => \%SHIPPED,
                 'kanban-issues-karr-ticket'       => \%TICKET );
    for my $name ( sort keys %sets ) {
        my $share = $SHARE_LIB->child( qw( auto share dist App-karr ), $name );
        for my $rel ( sort keys %{ $sets{$name} } ) {
            my $file = $share->child($rel);
            $file->parent->mkpath;
            $file->spew_utf8( $sets{$name}{$rel} );
        }
    }
}

# In-process runner (t/lib/TestKarr.pm). File::ShareDir searches @INC at run
# time, so the share dir of this file's making goes in front for the call, as
# -I did for a child: in @INC for the in-process run, in PERL5LIB for the
# child KARR_TEST_SUBPROC starts (k402).
sub run_karr {
    my ( $cwd, @args ) = @_;
    local @INC = ( "$SHARE_LIB", @INC );
    local $ENV{PERL5LIB} = join $Config::Config{path_sep}, "$SHARE_LIB",
        grep { length } $ENV{PERL5LIB} // ();
    return TestKarr::run_karr( $cwd, @args );
}

sub ino { my @st = stat "$_[0]" or return; return $st[1] }

sub target_dir { path( $_[0] )->child('.claude/skills/kanban-issues-karr-coordination') }
sub ticket_dir { path( $_[0] )->child('.claude/skills/kanban-issues-karr-ticket') }

# Every shipped file is present under $dir with the shipped content.
sub is_installed_set {
    my ( $dir, $label, $set ) = @_;
    $set //= \%SHIPPED;
    for my $rel ( sort keys %$set ) {
        my $file = $dir->child($rel);
        ok( $file->exists, "$label: $rel is there" ) or next;
        is( $file->slurp_utf8, $set->{$rel}, "$label: $rel has the shipped content" );
    }
}

sub fresh_install {
    my $dir = tempdir( CLEANUP => 1 );
    my $r = run_karr( $dir, 'skill', 'install', '--agent', 'claude-code' );
    is( $r->{exit}, 0, 'install exits 0' ) or diag "stderr: $r->{stderr}";
    return $dir;
}

subtest 'install writes SKILL.md and every reference' => sub {
    my $dir = tempdir( CLEANUP => 1 );
    my $r = run_karr( $dir, 'skill', 'install', '--agent', 'claude-code', '--json' );
    is( $r->{exit}, 0, 'install exits 0' ) or diag "stderr: $r->{stderr}";

    my $data = eval { decode_json( $r->{stdout} ) };
    ok( $data, 'and prints JSON' ) or diag "stdout: $r->{stdout}";
    is( $data->[0]{skill}, 'kanban-issues-karr-coordination', 'the first entry is the coordination skill' );
    is( $data->[0]{status}, 'installed', 'status is installed' );
    is( $data->[0]{path}, target_dir($dir)->child('SKILL.md')->stringify,
        'path is still the absolute SKILL.md, as before #285' );
    is( $data->[1]{skill}, 'kanban-issues-karr-ticket', 'the second the ticket skill' );
    is( $data->[1]{status}, 'installed', 'installed as well' );
    is( scalar @{ $data || [] }, 2, 'and nothing else is reported' );

    is_installed_set( target_dir($dir), 'install' );
    is_installed_set( ticket_dir($dir), 'install (ticket)', \%TICKET );

    my $c = run_karr( $dir, 'skill', 'check', '--agent', 'claude-code' );
    is( $c->{exit}, 0, 'check exits 0 right after install' ) or diag "stderr: $c->{stderr}";
    like( $c->{stdout}, qr/current/, 'and says current' );

    my $again = run_karr( $dir, 'skill', 'install', '--agent', 'claude-code' );
    is( $again->{exit}, 0, 'a second install exits 0' );
    like( $again->{stdout}, qr/already installed/, 'and leaves an installed target alone' );
};

subtest 'check: a missing reference is outdated; update puts it back in place' => sub {
    my $dir       = fresh_install();
    my $target    = target_dir($dir);
    my $skill     = $target->child('SKILL.md');
    my $ref       = $target->child('references/queries.md');
    my $skill_ino = ino($skill);

    $ref->remove or die "remove $ref: $!";

    my $c = run_karr( $dir, 'skill', 'check', '--agent', 'claude-code' );
    is( $c->{exit}, 1, 'check exits 1 with one reference missing' ) or diag "stderr: $c->{stderr}";
    like( $c->{stdout}, qr/outdated/, 'and says outdated' );

    my $j = run_karr( $dir, 'skill', 'check', '--agent', 'claude-code', '--json' );
    is( $j->{exit}, 1, '--json: same exit' );
    my $data = eval { decode_json( $j->{stdout} ) };
    is( $data->[0]{status}, 'outdated', '--json: status outdated' );

    my $u = run_karr( $dir, 'skill', 'update', '--agent', 'claude-code' );
    is( $u->{exit}, 0, 'update exits 0' ) or diag "stderr: $u->{stderr}";
    like( $u->{stdout}, qr/updated/, 'and reports an update' );
    ok( $ref->exists, 'the reference is back' );
    is( $ref->slurp_utf8, $SHIPPED{'references/queries.md'}, 'with the shipped content' );
    is( ino($skill), $skill_ino, 'SKILL.md kept its inode' );
    is_installed_set( $target, 'after update' );

    $c = run_karr( $dir, 'skill', 'check', '--agent', 'claude-code' );
    is( $c->{exit}, 0, 'check is current again' );
};

subtest 'check: a differing reference is outdated; update rewrites it in place' => sub {
    my $dir     = fresh_install();
    my $target  = target_dir($dir);
    my $ref     = $target->child('references/cards.md');
    my $ref_ino = ino($ref);
    # Changed in place, so the inode compared against below is the one that
    # was there.
    $ref->append_utf8( { truncate => 1 }, "# stale \x{2014} an older release's copy\n" );

    my $c = run_karr( $dir, 'skill', 'check', '--agent', 'claude-code' );
    is( $c->{exit}, 1, 'check exits 1 with one reference differing' ) or diag "stderr: $c->{stderr}";
    like( $c->{stdout}, qr/outdated/, 'and says outdated' );

    my $u = run_karr( $dir, 'skill', 'update', '--agent', 'claude-code' );
    is( $u->{exit}, 0, 'update exits 0' ) or diag "stderr: $u->{stderr}";
    like( $u->{stdout}, qr/updated/, 'and reports an update' );
    is( $ref->slurp_utf8, $SHIPPED{'references/cards.md'}, 'the reference carries the shipped content again' );
    is( ino($ref), $ref_ino, 'written through its existing inode' );

    $u = run_karr( $dir, 'skill', 'update', '--agent', 'claude-code' );
    like( $u->{stdout}, qr/already current/, 'a second update has nothing to do' );
};

subtest 'a file in the target that is not shipped survives update' => sub {
    my $dir       = fresh_install();
    my $target    = target_dir($dir);
    my $stray_ref = $target->child('references/dropped.md');
    my $stray_txt = $target->child('notes.txt');
    $stray_ref->spew_utf8("# a reference a later release dropped\n");
    $stray_txt->spew_utf8("someone's notes\n");

    my $c = run_karr( $dir, 'skill', 'check', '--agent', 'claude-code' );
    is( $c->{exit}, 0, 'check ignores files that are not shipped' ) or diag "stderr: $c->{stderr}";
    like( $c->{stdout}, qr/current/, 'and says current' );

    my $u = run_karr( $dir, 'skill', 'update', '--agent', 'claude-code' );
    like( $u->{stdout}, qr/already current/, 'update has nothing to do either' );
    ok( $stray_ref->exists, 'the stray reference is still there' );

    # And when there IS something to update, the strays still stay.
    $target->child('references/queries.md')->remove or die "remove: $!";
    $u = run_karr( $dir, 'skill', 'update', '--agent', 'claude-code' );
    like( $u->{stdout}, qr/updated/, 'a real update happened' );
    is( $stray_ref->slurp_utf8, "# a reference a later release dropped\n", 'the stray reference is untouched' );
    is( $stray_txt->slurp_utf8, "someone's notes\n", 'and so is the stray text file' );
    is_installed_set( $target, 'after update' );
};

subtest 'not installed stays keyed on SKILL.md' => sub {
    my $dir    = tempdir( CLEANUP => 1 );
    my $target = target_dir($dir);
    # References without a SKILL.md: not an install, whatever is under it.
    $target->child('references')->mkpath;
    $target->child('references/cards.md')->spew_utf8( $SHIPPED{'references/cards.md'} );

    my $c = run_karr( $dir, 'skill', 'check', '--agent', 'claude-code' );
    is( $c->{exit}, 0, 'check exits 0' ) or diag "stderr: $c->{stderr}";
    like( $c->{stdout}, qr/not installed/, 'and says not installed' );

    my $u = run_karr( $dir, 'skill', 'update', '--agent', 'claude-code' );
    like( $u->{stdout}, qr/not installed/, 'update says the same' );
    ok( !$target->child('SKILL.md')->exists, 'and writes nothing' );

    my $i = run_karr( $dir, 'skill', 'install', '--agent', 'claude-code' );
    like( $i->{stdout}, qr/installed to/, 'install, without --force, installs' );
    is_installed_set( $target, 'install' );
};

subtest 'install --force rewrites everything; without it, nothing' => sub {
    my $dir       = fresh_install();
    my $target    = target_dir($dir);
    my $skill     = $target->child('SKILL.md');
    my $skill_ino = ino($skill);
    $skill->append_utf8( { truncate => 1 }, "# an old SKILL.md\n" );
    $target->child('references/cards.md')->remove or die "remove: $!";

    my $i = run_karr( $dir, 'skill', 'install', '--agent', 'claude-code' );
    like( $i->{stdout}, qr/already installed/, 'without --force: left alone' );
    is( $skill->slurp_utf8, "# an old SKILL.md\n", 'SKILL.md untouched' );
    ok( !$target->child('references/cards.md')->exists, 'the missing reference stays missing' );

    $i = run_karr( $dir, 'skill', 'install', '--force', '--agent', 'claude-code' );
    is( $i->{exit}, 0, '--force exits 0' ) or diag "stderr: $i->{stderr}";
    like( $i->{stdout}, qr/installed to/, 'and installs' );
    is_installed_set( $target, 'install --force' );
    is( ino($skill), $skill_ino, 'SKILL.md kept its inode' );
};

subtest 'init --claude-skill writes the references too' => sub {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0
        or plan skip_all => 'git init failed';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
    system( 'git', '-C', $repo, 'config', 'user.name',  'Test User' );

    my $r = run_karr( $repo, 'init', '--claude-skill' );
    is( $r->{exit}, 0, 'init --claude-skill exits 0' ) or diag "stderr: $r->{stderr}";
    my $skill = target_dir($repo)->child('SKILL.md');
    like( $r->{stdout}, qr/\QInstalled Claude Code skill to $skill\E/,
        'and still names the SKILL.md it wrote' );
    my $ticket = ticket_dir($repo)->child('SKILL.md');
    like( $r->{stdout}, qr/\QInstalled Claude Code skill to $ticket\E/,
        'and the ticket skill it wrote beside it' );
    is_installed_set( target_dir($repo), 'init --claude-skill' );
    is_installed_set( ticket_dir($repo), 'init --claude-skill (ticket)', \%TICKET );

    my $c = run_karr( $repo, 'skill', 'check', '--agent', 'claude-code' );
    is( $c->{exit}, 0, 'karr skill check agrees the install is current' ) or diag "stderr: $c->{stderr}";
};
}

#### from t/302-skill-retired-cli-dir.t ####
{
  package T302;
  use Test::More;

use TestEnv;    # k370: child karr processes load the test sandbox guard
use TestKarr ();
use Config ();
use File::Temp qw( tempdir );
use Cwd qw( abs_path getcwd );
use Path::Tiny qw( path );
use JSON::MaybeXS qw( decode_json );

# The single bundled skill kanban-issues-karr-cli was split into
# kanban-issues-karr-coordination and kanban-issues-karr-ticket. A project that
# installed the old one still has .claude/skills/kanban-issues-karr-cli/, and
# left there it briefs an agent with the old text next to the new pair. So:
#
#   install  writes the pair and removes the retired directory, reported
#            `removed` (plain and --json, with the directory's path);
#   update   treats the retired directory as an install: writes the pair and
#            removes it -- `karr skill update` alone migrates an old install;
#   check    reports it `stale` and exits 1 (ADR 0002: the check ran and
#            found work for update -- a runtime answer, not a usage error),
#            and calls the missing pair members `outdated`, not `not installed`;
#   init --claude-skill removes it the way install does.
#
# Removal unlinks: a hardlinked file in the retired directory loses only this
# project's link, a symlinked directory loses the link and not its target.
#
# Everything runs in File::Temp directories against a share dir of this
# file's own making (ahead of @INC so File::ShareDir resolves to it, the
# t/146 trick), never against the developer's tree, the real share/ or a board.

my $ROOT = abs_path('.');

my @PAIR    = qw( kanban-issues-karr-coordination kanban-issues-karr-ticket );
my $RETIRED = 'kanban-issues-karr-cli';

my %SHIPPED = (
    'kanban-issues-karr-coordination' => {
        'SKILL.md'            => "---\nname: kanban-issues-karr-coordination\n---\n# board \x{2014} all of it\n",
        'references/cards.md' => "# cards \x{2026}\n",
    },
    'kanban-issues-karr-ticket' => {
        'SKILL.md' => "---\nname: kanban-issues-karr-ticket\n---\n# one card \x{2014} yours\n",
    },
);

my $SHARE_LIB = path( tempdir( CLEANUP => 1 ) );
for my $name (@PAIR) {
    my $share = $SHARE_LIB->child( qw( auto share dist App-karr ), $name );
    for my $rel ( sort keys %{ $SHIPPED{$name} } ) {
        my $file = $share->child($rel);
        $file->parent->mkpath;
        $file->spew_utf8( $SHIPPED{$name}{$rel} );
    }
}

# In-process runner (t/lib/TestKarr.pm). File::ShareDir searches @INC at run
# time, so the share dir of this file's making goes in front for the call, as
# -I did for a child: in @INC for the in-process run, in PERL5LIB for the
# child KARR_TEST_SUBPROC starts (k402).
sub run_karr {
    my ( $cwd, @args ) = @_;
    local @INC = ( "$SHARE_LIB", @INC );
    local $ENV{PERL5LIB} = join $Config::Config{path_sep}, "$SHARE_LIB",
        grep { length } $ENV{PERL5LIB} // ();
    return TestKarr::run_karr( $cwd, @args );
}

sub skills_base { path( $_[0] )->child('.claude/skills') }
sub retired_dir { skills_base( $_[0] )->child($RETIRED) }

# A target holding what an earlier release installed: the retired skill, with
# a reference under it, and nothing of the pair.
sub old_install {
    my $dir = path( tempdir( CLEANUP => 1 ) );
    my $old = retired_dir($dir);
    $old->child('references')->mkpath;
    $old->child('SKILL.md')->spew_utf8("---\nname: $RETIRED\n---\n# the old single skill\n");
    $old->child('references/cards.md')->spew_utf8("# old cards\n");
    return $dir;
}

sub pair_is_installed {
    my ( $dir, $label ) = @_;
    for my $name (@PAIR) {
        for my $rel ( sort keys %{ $SHIPPED{$name} } ) {
            my $file = skills_base($dir)->child( $name, $rel );
            ok( $file->exists, "$label: $name/$rel is there" ) or next;
            is( $file->slurp_utf8, $SHIPPED{$name}{$rel}, "$label: $name/$rel has the shipped content" );
        }
    }
}

sub by_skill {
    my ($data) = @_;
    return { map { ( $_->{skill} => $_ ) } @{ $data || [] } };
}

subtest 'check reports the retired directory as stale and exits 1' => sub {
    my $dir = old_install();

    my $c = run_karr( $dir, 'skill', 'check', '--agent', 'claude-code' );
    is( $c->{exit}, 1, 'check exits 1' ) or diag "stderr: $c->{stderr}";
    like( $c->{stdout}, qr/^claude-code\s+\Q$RETIRED\E\s+stale/m,
        'the retired skill is named and called stale' );
    like( $c->{stdout}, qr/\Q${\ retired_dir($dir) }\E/, 'with the directory it found' );
    like( $c->{stdout}, qr/karr skill update/, 'and what to run about it' );
    for my $name (@PAIR) {
        like( $c->{stdout}, qr/^claude-code\s+\Q$name\E\s+outdated$/m,
            "$name is outdated, not 'not installed': the target has the karr skill" );
    }

    my $j = run_karr( $dir, 'skill', 'check', '--agent', 'claude-code', '--json' );
    is( $j->{exit}, 1, '--json: same exit' );
    my $data = eval { decode_json( $j->{stdout} ) };
    ok( $data, '--json: parses' ) or diag "stdout: $j->{stdout}";
    my $by = by_skill($data);
    is( $by->{$RETIRED}{status}, 'stale', '--json: the retired skill is stale' );
    is( $by->{$RETIRED}{path}, retired_dir($dir)->stringify, '--json: with its absolute path' );
    is( $by->{$RETIRED}{agent}, 'claude-code', '--json: and its agent' );
    is( $by->{$_}{status}, 'outdated', "--json: $_ outdated" ) for @PAIR;

    ok( retired_dir($dir)->child('SKILL.md')->exists, 'check removed nothing' );

    # Stale alone is enough: with the pair current, the leftover still fails.
    my $u = run_karr( $dir, 'skill', 'update', '--agent', 'claude-code' );
    is( $u->{exit}, 0, 'update exits 0' ) or diag "stderr: $u->{stderr}";
    retired_dir($dir)->child('SKILL.md')->parent->mkpath;
    retired_dir($dir)->child('SKILL.md')->spew_utf8("# back again\n");
    $c = run_karr( $dir, 'skill', 'check', '--agent', 'claude-code' );
    is( $c->{exit}, 1, 'a current pair plus the leftover still exits 1' );
    like( $c->{stdout}, qr/^claude-code\s+\Q$_\E\s+current$/m, "$_ current" ) for @PAIR;
};

subtest 'update migrates an old install: writes the pair, removes the retired directory' => sub {
    my $dir = old_install();

    my $u = run_karr( $dir, 'skill', 'update', '--agent', 'claude-code', '--json' );
    is( $u->{exit}, 0, 'update exits 0' ) or diag "stderr: $u->{stderr}";
    my $data = eval { decode_json( $u->{stdout} ) };
    ok( $data, 'and prints JSON' ) or diag "stdout: $u->{stdout}";
    my $by = by_skill($data);
    is( $by->{$RETIRED}{status}, 'removed', 'the retired skill is reported removed' );
    is( $by->{$RETIRED}{path}, retired_dir($dir)->stringify, 'with the directory it removed' );
    is( $by->{$_}{status}, 'updated', "$_ updated" ) for @PAIR;

    ok( !retired_dir($dir)->exists, 'the retired directory is gone' );
    pair_is_installed( $dir, 'update' );

    my $c = run_karr( $dir, 'skill', 'check', '--agent', 'claude-code' );
    is( $c->{exit}, 0, 'check is clean afterwards' ) or diag "stdout: $c->{stdout}";
    unlike( $c->{stdout}, qr/\Q$RETIRED\E/, 'and has nothing to say about the retired skill' );

    my $again = run_karr( $dir, 'skill', 'update', '--agent', 'claude-code' );
    unlike( $again->{stdout}, qr/removed/, 'a second update removes nothing' );
    like( $again->{stdout}, qr/already current/, 'and finds the pair current' );
};

subtest 'update, plain output, names the removal' => sub {
    my $dir = old_install();
    my $u = run_karr( $dir, 'skill', 'update', '--agent', 'claude-code' );
    is( $u->{exit}, 0, 'update exits 0' ) or diag "stderr: $u->{stderr}";
    like( $u->{stdout}, qr/^claude-code\s+\Q$RETIRED\E\s+removed \Q${\ retired_dir($dir) }\E/m,
        'one line: agent, retired skill, removed, the directory' );
};

subtest 'update leaves an agent with none of them alone' => sub {
    my $dir = path( tempdir( CLEANUP => 1 ) );
    skills_base($dir)->child('something-else')->mkpath;
    my $u = run_karr( $dir, 'skill', 'update', '--agent', 'claude-code' );
    is( $u->{exit}, 0, 'update exits 0' );
    like( $u->{stdout}, qr/not installed/, 'not installed' );
    ok( !skills_base($dir)->child($_)->exists, "$_ was not written" ) for @PAIR;
    ok( skills_base($dir)->child('something-else')->exists, 'another skill is untouched' );
};

subtest 'install writes the pair and removes the retired directory' => sub {
    my $dir = old_install();

    my $i = run_karr( $dir, 'skill', 'install', '--agent', 'claude-code' );
    is( $i->{exit}, 0, 'install exits 0' ) or diag "stderr: $i->{stderr}";
    like( $i->{stdout}, qr/^claude-code\s+\Q$RETIRED\E\s+removed /m, 'and says it removed the retired skill' );
    ok( !retired_dir($dir)->exists, 'which is gone' );
    pair_is_installed( $dir, 'install' );

    # Pair already there, leftover back: install without --force leaves the
    # pair alone and still removes the leftover.
    retired_dir($dir)->mkpath;
    retired_dir($dir)->child('SKILL.md')->spew_utf8("# back again\n");
    my $j = run_karr( $dir, 'skill', 'install', '--agent', 'claude-code', '--json' );
    is( $j->{exit}, 0, 'a second install exits 0' ) or diag "stderr: $j->{stderr}";
    my $by = by_skill( eval { decode_json( $j->{stdout} ) } );
    is( $by->{$_}{status}, 'exists', "$_ exists" ) for @PAIR;
    is( $by->{$RETIRED}{status}, 'removed', 'the leftover is removed all the same' );
    is( $by->{$RETIRED}{path}, retired_dir($dir)->stringify, 'reported with its path' );
    ok( !retired_dir($dir)->exists, 'and gone' );
};

subtest 'a hardlinked retired skill loses only this link' => sub {
    my $dir   = old_install();
    my $old   = retired_dir($dir)->child('SKILL.md');
    my $other = path( tempdir( CLEANUP => 1 ) )->child('SKILL.md');
    plan skip_all => 'filesystem does not support hardlinks' unless link( "$old", "$other" );
    my $content = $other->slurp_utf8;

    my $u = run_karr( $dir, 'skill', 'update', '--agent', 'claude-code' );
    is( $u->{exit}, 0, 'update exits 0' ) or diag "stderr: $u->{stderr}";
    ok( !retired_dir($dir)->exists, 'the retired directory is gone here' );
    ok( $other->exists, 'the other project still has its link' );
    is( $other->slurp_utf8, $content, 'with the content it had' );
    is( ( stat "$other" )[3], 1, 'now the only link' );
};

subtest 'a symlinked retired directory is unlinked, not emptied' => sub {
    my $dir  = path( tempdir( CLEANUP => 1 ) );
    my $real = path( tempdir( CLEANUP => 1 ) )->child($RETIRED);
    $real->mkpath;
    $real->child('SKILL.md')->spew_utf8("# kept elsewhere\n");
    skills_base($dir)->mkpath;
    plan skip_all => 'no symlinks here'
        unless eval { symlink( "$real", retired_dir($dir)->stringify ) };

    my $i = run_karr( $dir, 'skill', 'install', '--agent', 'claude-code' );
    is( $i->{exit}, 0, 'install exits 0' ) or diag "stderr: $i->{stderr}";
    ok( !-l retired_dir($dir)->stringify, 'the symlink is gone' );
    is( $real->child('SKILL.md')->slurp_utf8, "# kept elsewhere\n", 'and what it pointed to is untouched' );
};

subtest 'a retired directory that cannot be removed is one clean error' => sub {
    plan skip_all => 'running as root: permissions are not enforced' if $> == 0;

    my $dir = old_install();
    my $u = run_karr( $dir, 'skill', 'update', '--agent', 'claude-code' );
    is( $u->{exit}, 0, 'first, a normal migration' ) or diag "stderr: $u->{stderr}";

    # The pair is current and writable; only the directory holding the skills
    # refuses a removal.
    retired_dir($dir)->child('SKILL.md')->parent->mkpath;
    retired_dir($dir)->child('SKILL.md')->spew_utf8("# back again\n");
    chmod 0500, skills_base($dir)->stringify;
    my $r = run_karr( $dir, 'skill', 'update', '--agent', 'claude-code' );
    chmod 0700, skills_base($dir)->stringify;

    is( $r->{exit}, 1, 'exit 1: a runtime failure (ADR 0002)' );
    like( $r->{stderr}, qr/^Could not remove \Q${\ retired_dir($dir) }\E/m, 'naming the directory' );
    unlike( $r->{stderr}, qr/ at \S+ line \d+/, 'with no source location' ) or diag $r->{stderr};
    my @lines = grep { length } split /\n/, $r->{stderr};
    is( scalar(@lines), 1, 'on one line' ) or diag $r->{stderr};
};

subtest 'init --claude-skill removes the retired directory like install' => sub {
    my $repo = old_install();
    system( 'git', 'init', '-q', "$repo" ) == 0
        or plan skip_all => 'git init failed';
    system( 'git', '-C', "$repo", 'config', 'user.email', 'test@example.com' );
    system( 'git', '-C', "$repo", 'config', 'user.name',  'Test User' );

    my $r = run_karr( $repo, 'init', '--new-board', '--claude-skill' );
    is( $r->{exit}, 0, 'init --claude-skill exits 0' ) or diag "stderr: $r->{stderr}";
    ok( !retired_dir($repo)->exists, 'the retired directory is gone' );
    like( $r->{stdout}, qr/\QRemoved retired Claude Code skill ${\ retired_dir($repo) }\E/,
        'and init says so' );
    pair_is_installed( $repo, 'init --claude-skill' );
};
}

#### from t/144-skill-write-in-place.t ####
{
  package T144;
  use Test::More;

use TestKarr ();
use Config ();
use TestInode qw( is_ino isnt_ino );
use File::Temp qw( tempdir );
use Path::Tiny qw( path );

use App::karr::Cmd::Skill;

# Ticket #142: `karr skill update` silently broke hardlink chains.
#
# A SKILL.md is not an ordinary file. Skills are shared between projects as a
# manage-skills hardlink chain: one inode, the same relative path under
# .claude/skills in dozens of checkouts. Path::Tiny's spew_utf8 writes a temp
# file and renames it over the target, so the updated path lands on a fresh
# inode -- it gets the new text and every other project keeps the old inode
# with the old text, link count silently down by one. Found during agent setup
# in kubernetes-ocp, where the workaround was piping `karr skill show` through
# a shell redirect.
#
# The property pinned here is the one that matters to those other projects:
# after a write, the target path is still the same inode it was before, so the
# whole chain sees the new content. The mechanism (append_utf8 with truncate)
# is deliberately not what is asserted -- any in-place write may replace it.

# Non-ASCII on purpose: an in-place write must keep the same single UTF-8
# encode spew_utf8 did (App::karr::Encoding: files are character-level, nothing
# may encode on top). Spelled with \x{} so this file needs no source encoding.
my $OLD = "# karr skill \x{2014} old\n";
my $NEW = "# karr skill \x{2014} new\n\nBl\x{00f6}cke \x{2026} \x{00fc}ml\x{00e4}ute\n";
# Since #285 the skill ships references/*.md beside SKILL.md. One such file,
# to pin that update and install carry it along without touching SKILL.md's
# inode.
my $REF = "# reference \x{2014} Bl\x{00f6}cke\n";

# (dev, inode, link count) of a path, without following the last symlink.
sub ident {
    my ($path) = @_;
    my @st = stat "$path" or return;
    return { dev => $st[0], ino => $st[1], nlink => $st[3] };
}

sub linked_pair {
    my ($dir, $content) = @_;
    my $a = path($dir)->child('a/SKILL.md');
    my $b = path($dir)->child('b/SKILL.md');
    $a->parent->mkpath;
    $b->parent->mkpath;
    $a->spew_utf8($content);
    link( "$a", "$b" ) or return;
    return ( $a, $b );
}

subtest 'the premise: spew_utf8 really does rehome the inode' => sub {
    # Without this, the test below could pass against a broken implementation
    # on a system where the hazard does not exist at all.
    my $dir = tempdir( CLEANUP => 1 );
    my ( $primary, $secondary ) = linked_pair( $dir, $OLD );
    plan skip_all => 'filesystem does not support hardlinks' unless $primary;

    my $before = ident($primary);
    is( $before->{nlink}, 2, 'the two paths start out as one inode with two links' );

    $primary->spew_utf8($NEW);

    isnt_ino( ident($primary)->{ino}, $before->{ino}, 'spew_utf8 leaves the path on a different inode' );
    is_ino( ident($secondary)->{ino}, $before->{ino}, 'the other link keeps the original inode' );
    is( $secondary->slurp_utf8, $OLD, 'and therefore still holds the old content' );
    is( ident($secondary)->{nlink}, 1, 'link count dropped, with nothing said' );
};

subtest '_write_skill keeps the inode, so every link in the chain updates' => sub {
    my $dir = tempdir( CLEANUP => 1 );
    my ( $primary, $secondary ) = linked_pair( $dir, $OLD );
    plan skip_all => 'filesystem does not support hardlinks' unless $primary;

    my $before = ident($primary);

    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, $_[0] };
    App::karr::Cmd::Skill->new->_write_skill( $primary, $NEW );

    my $after = ident($primary);
    is( $after->{dev}, $before->{dev}, 'same device' );
    is_ino( $after->{ino}, $before->{ino}, 'same inode: the write went through the existing file' );
    is( $after->{nlink}, 2, 'link count is untouched' );
    is_ino( ident($secondary)->{ino}, $before->{ino}, 'the second path is still that same inode' );

    is( $primary->slurp_utf8, $NEW, 'the written path has the new content' );
    is( $secondary->slurp_utf8, $NEW, 'and so does every other project on the chain' );

    # Truncation, not overwrite-in-front: $NEW is longer here, but a shorter
    # replacement must not leave a tail of the old file behind.
    App::karr::Cmd::Skill->new->_write_skill( $primary, "short\n" );
    is( $secondary->slurp_utf8, "short\n", 'a shorter write truncates rather than overwriting in place' );
    is_ino( ident($primary)->{ino}, $before->{ino}, 'still the same inode afterwards' );

    is( scalar(@warnings), 0, 'an in-place write says nothing' )
        or diag "warnings emitted: @warnings";
};

subtest 'the content is encoded exactly once' => sub {
    my $dir  = tempdir( CLEANUP => 1 );
    my $file = path($dir)->child('SKILL.md');

    App::karr::Cmd::Skill->new->_write_skill( $file, $NEW );

    my $raw = do {
        open my $fh, '<:raw', "$file" or die "open $file: $!";
        local $/;
        <$fh>;
    };
    is( $raw, "# karr skill \xe2\x80\x94 new\n\nBl\xc3\xb6cke \xe2\x80\xa6 \xc3\xbcml\xc3\xa4ute\n",
        'UTF-8 on disk, encoded once' );
    is( $file->slurp_utf8, $NEW, 'and it reads back as the characters that went in' );
};

subtest 'a target that does not exist yet is still created' => sub {
    my $dir  = tempdir( CLEANUP => 1 );
    my $file = path($dir)->child('deep/skills/kanban-issues-karr-ticket/SKILL.md');

    ok( !$file->exists, 'nothing there to begin with' );
    App::karr::Cmd::Skill->new->_write_skill( $file, $NEW );

    ok( $file->exists, 'the file was created' );
    is( $file->slurp_utf8, $NEW, 'with the right content' );
    is( ident($file)->{nlink}, 1, 'one link, as a fresh file should have' );
    ok( -d $file->parent, 'and its directory tree was made' );
};

subtest 'a symlinked target is written through, and stays a symlink' => sub {
    my $dir  = tempdir( CLEANUP => 1 );
    my $real = path($dir)->child('real/SKILL.md');
    $real->parent->mkpath;
    $real->spew_utf8($OLD);

    my $chained = path($dir)->child('chain/SKILL.md');
    $chained->parent->mkpath;
    plan skip_all => 'filesystem does not support hardlinks'
        unless link( "$real", "$chained" );

    my $link = path($dir)->child('link/SKILL.md');
    $link->parent->mkpath;
    plan skip_all => 'filesystem does not support symlinks'
        unless eval { symlink( "$real", "$link" ) };

    my $before = ident($real);
    App::karr::Cmd::Skill->new->_write_skill( $link, $NEW );

    ok( -l "$link", 'the symlink is still a symlink, not replaced by a regular file' );
    is_ino( ident($real)->{ino}, $before->{ino}, 'its target kept its inode' );
    is( $real->slurp_utf8, $NEW, 'the target got the new content' );
    is( $chained->slurp_utf8, $NEW, 'and the hardlink to that target sees it too' );
};

subtest 'a read-only target is still updated, and a broken chain is reported' => sub {
    plan skip_all => 'running as root: a read-only file is still writable'
        if $> == 0;

    my $dir = tempdir( CLEANUP => 1 );
    my ( $primary, $secondary ) = linked_pair( $dir, $OLD );
    plan skip_all => 'filesystem does not support hardlinks' unless $primary;
    chmod 0444, "$primary" or plan skip_all => "cannot chmod the target: $!";
    plan skip_all => 'the target is writable despite mode 0444' if -w "$primary";

    my $before = ident($primary);
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, $_[0] };
    App::karr::Cmd::Skill->new->_write_skill( $primary, $NEW );

    # Before the fix this case worked (the rename only needs a writable
    # directory), so it keeps working -- but it is now the one path where the
    # chain cannot survive, and that is said out loud rather than done quietly.
    is( $primary->slurp_utf8, $NEW, 'the read-only target was updated, as it was before' );
    isnt_ino( ident($primary)->{ino}, $before->{ino}, 'by replacement: in-place was impossible here' );
    is( $secondary->slurp_utf8, $OLD, 'so the other link is left on the old content' );

    is( scalar(@warnings), 1, 'exactly one warning' ) or diag "warnings emitted: @warnings";
    like( $warnings[0], qr/could not be written in place/, 'it says the write was not in place' );
    like( $warnings[0], qr/hardlink/, 'and that a hardlink is affected' );
    unlike( $warnings[0], qr/ at \S+ line \d+/, 'no karr source location in it' )
        or diag "warning was: $warnings[0]";

    chmod 0644, "$primary", "$secondary";
};

subtest 'a read-only target with no other links warns about nothing' => sub {
    plan skip_all => 'running as root: a read-only file is still writable'
        if $> == 0;

    my $dir  = tempdir( CLEANUP => 1 );
    my $file = path($dir)->child('SKILL.md');
    $file->spew_utf8($OLD);
    chmod 0444, "$file" or plan skip_all => "cannot chmod the target: $!";
    plan skip_all => 'the target is writable despite mode 0444' if -w "$file";

    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, $_[0] };
    App::karr::Cmd::Skill->new->_write_skill( $file, $NEW );

    is( $file->slurp_utf8, $NEW, 'still updated' );
    is( scalar(@warnings), 0, 'no chain to break, so no noise' )
        or diag "warnings emitted: @warnings";

    chmod 0644, "$file";
};

subtest 'an unwritable directory is still a clean one-line error' => sub {
    plan skip_all => 'running as root: an unwritable directory is still writable'
        if $> == 0;

    my $dir = tempdir( CLEANUP => 1 );
    my $sub = path($dir)->child('skills');
    $sub->mkpath;
    chmod 0500, "$sub" or plan skip_all => "cannot chmod the directory: $!";

    my $err = do {
        local $@;
        eval { App::karr::Cmd::Skill->new->_write_skill( $sub->child('SKILL.md'), $NEW ); 1 };
        $@;
    };
    chmod 0700, "$sub";

    like( $err, qr/^Could not write /, 'reported as a write failure (ticket #77 wording kept)' );
    like( $err, qr/Permission denied/, 'with the reason from the OS' );
    unlike( $err, qr/ at \S+ line \d+/, 'and no source location' ) or diag "error was: $err";
    my @lines = split /\n/, $err;
    is( scalar(@lines), 1, 'exactly one line' ) or diag "error was: $err";
};

subtest '_write_skill_files writes a whole set, each file in place' => sub {
    my $dir = tempdir( CLEANUP => 1 );
    my ( $primary, $secondary ) = linked_pair( $dir, $OLD );
    plan skip_all => 'filesystem does not support hardlinks' unless $primary;

    my $target = $primary->parent;
    my $before = ident($primary);
    App::karr::Cmd::Skill->new->_write_skill_files( $target, {
        'SKILL.md'            => $NEW,
        'references/extra.md' => $REF,
    } );

    is_ino( ident($primary)->{ino}, $before->{ino}, 'SKILL.md went through its existing inode' );
    is( $secondary->slurp_utf8, $NEW, 'so the other link sees the new content' );
    my $reference = $target->child('references/extra.md');
    ok( $reference->exists, 'references/ was created on the way and the reference written' );
    is( $reference->slurp_utf8, $REF, 'with the content handed in, as characters' );

    # A partial set is a partial write: what update hands over after finding
    # only the reference stale. SKILL.md is not touched at all.
    my $mtime = ( stat "$primary" )[9];
    App::karr::Cmd::Skill->new->_write_skill_files( $target, { 'references/extra.md' => "short\n" } );
    is( $reference->slurp_utf8, "short\n", 'only the file in the set was written' );
    is( $primary->slurp_utf8, $NEW, 'SKILL.md still holds what it held' );
};

subtest 'karr skill install/update through the CLI keep the inode' => sub {
    my $dir = tempdir( CLEANUP => 1 );

    # A share dir of our own, ahead of everything else in @INC, so the run
    # reads a skill we control rather than an installed App::karr's (t/146 has
    # the long version of why this matters). The #285 layout: a directory
    # with SKILL.md and references/ under it. It holds both shipped skills, so
    # that neither is looked up in a checkout, which blib/ does not have.
    my $share_lib = path( tempdir( CLEANUP => 1 ) );
    my $coord = "# coordination \x{2014} planted\n";
    my $coord_dir = $share_lib->child(qw( auto share dist App-karr kanban-issues-karr-coordination ));
    $coord_dir->mkpath;
    $coord_dir->child('SKILL.md')->spew_utf8($coord);
    my $share_dir = $share_lib->child(qw( auto share dist App-karr kanban-issues-karr-ticket ));
    $share_dir->child('references')->mkpath;
    $share_dir->child('SKILL.md')->spew_utf8($NEW);
    $share_dir->child('references/extra.md')->spew_utf8($REF);

    my $installed = path($dir)->child('.claude/skills/kanban-issues-karr-ticket/SKILL.md');
    $installed->parent->mkpath;
    $installed->spew_utf8($OLD);
    my $chained = path($dir)->child('elsewhere/SKILL.md');
    $chained->parent->mkpath;
    plan skip_all => 'filesystem does not support hardlinks'
        unless link( "$installed", "$chained" );

    my $before = ident($installed);

    # In-process (k402); PERL5LIB for the child KARR_TEST_SUBPROC starts.
    my $run = sub {
        my (@args) = @_;
        local @INC = ( "$share_lib", @INC );
        local $ENV{PERL5LIB} = join $Config::Config{path_sep}, "$share_lib",
            grep { length } $ENV{PERL5LIB} // ();
        my $rv = TestKarr::run_karr( $dir, 'skill', @args );
        return @{$rv}{qw( exit stdout stderr )};
    };

    my ( $exit, $out, $err ) = $run->( 'update', '--agent', 'claude-code' );
    is( $exit, 0, 'karr skill update exits 0' ) or diag "stderr: $err";
    like( $out, qr/updated/, 'and reports the update' );
    is_ino( ident($installed)->{ino}, $before->{ino}, 'update wrote through the existing inode' );
    is( ident($installed)->{nlink}, 2, 'the chain still has both links' );
    is( $chained->slurp_utf8, $NEW, 'the other project sees the new skill' );

    my $reference = $installed->sibling('references/extra.md');
    ok( $reference->exists, 'update added the reference the target was missing (#285)' );
    is( $reference->slurp_utf8, $REF, 'with the shipped content' );
    is( path($dir)->child('.claude/skills/kanban-issues-karr-coordination/SKILL.md')->slurp_utf8,
        $coord, 'and the other skill came from the same share dir' );

    # A target whose SKILL.md is current and only lacks a reference: update
    # adds the reference and has no business touching SKILL.md at all -- its
    # inode, its links and its content all stay.
    $reference->remove or die "remove $reference: $!";
    ( $exit, $out, $err ) = $run->( 'update', '--agent', 'claude-code' );
    is( $exit, 0, 'update with only a reference missing exits 0' ) or diag "stderr: $err";
    like( $out, qr/updated/, 'and counts as an update' );
    ok( $reference->exists, 'the reference is back' );
    is_ino( ident($installed)->{ino}, $before->{ino}, 'SKILL.md kept its inode' );
    is( ident($installed)->{nlink}, 2, 'and both links' );
    is( $chained->slurp_utf8, $NEW, 'and its content' );

    # --force reinstall takes the same write path, so it must behave the same.
    $installed->append_utf8( { truncate => 1 }, $OLD );
    $reference->remove or die "remove $reference: $!";
    ( $exit, $out, $err ) = $run->( 'install', '--force', '--agent', 'claude-code' );
    is( $exit, 0, 'karr skill install --force exits 0' ) or diag "stderr: $err";
    is_ino( ident($installed)->{ino}, $before->{ino}, 'install --force wrote through it too' );
    is( $chained->slurp_utf8, $NEW, 'and the chain carries the new skill again' );
    is( $reference->slurp_utf8, $REF, 'and the reference is back beside it' );
};
}

#### from t/226-skill-root-dir.t ####
SKIP: {
  Test::More::skip( 'git older than 2.4', 1 ) unless TestGit::git_at_least( 2, 4 );
  package T226;
  use Test::More;

use TestKarr ();
use File::Temp qw( tempdir );
use Path::Tiny qw( path );
use JSON::MaybeXS qw( decode_json );

# Ticket #226: `karr --dir PATH skill install` accepted --dir, threw it away,
# and installed into the current directory instead -- reporting success with a
# relative path that names no tree at all. Measured before the fix, from skA
# with --dir pointing at skB (back when one skill, kanban-issues-karr-cli,
# shipped; the checks below look for the ticket skill of the pair that
# replaced it):
#
#   karr --dir .../skB skill install --agent claude-code
#   -> claude-code  installed to .claude/skills/kanban-issues-karr-cli/SKILL.md
#   (exit 0)
#   find skA skB -type f
#   -> .../skA/.claude/skills/kanban-issues-karr-cli/SKILL.md
#
# --dir is declared on App::karr::Role::BoardDiscovery, the root command
# composes it, MooX::Cmd parses the value and leaves it on the root instance in
# the command chain -- and App::karr::Cmd::Skill, which composes neither
# BoardDiscovery nor BoardAccess, never looked there. Unlike `dashboard`
# (#225), this one writes: a file landed in a repository the caller never
# named, and the message read like it had done what was asked.
#
# Refused rather than adopted, and the reason is the last subtest here:
# `skill`'s project-local target is the current directory, whether or not that
# directory is a repository at all -- it is the counterpart of --global's
# $HOME, not a board root. --dir means the seed of a search UPWARD for one
# repository's root (BoardDiscovery::_build_git_root), so honouring it would
# have meant either breaking every install outside a repository or giving the
# option a second, private meaning here. `karr init --claude-skill` writes the
# very same file through git_root and does honour --dir; that command needs a
# repository anyway, this one does not.
#
# Everything below runs inside File::Temp directories, with HOME redirected
# into one of them: `skill install` creates files, and none of them may ever
# land in the developer's own tree or home.

my $tmp  = path( tempdir( CLEANUP => 1 ) );
my $home = $tmp->child('home');
$home->mkpath;

# In-process runner (t/lib/TestKarr.pm), wrapped to keep this file's own env
# setup: HOME redirected so `skill install` never lands in the developer's
# real one, plus the two env vars every CLI test here has always pinned.
# KARR_TEST_SUBPROC=1 restores the old open3 path.
sub run_karr {
    my ( $cwd, @argv ) = @_;
    local $ENV{HOME}               = "$home";   # never the real one: this writes
    local $ENV{NO_COLOR}           = 1;
    local $ENV{KARR_NO_AUTO_FETCH} = 1;
    return TestKarr::run_karr( $cwd, @argv );
}

sub git_repo {
    my ($dir) = @_;
    $dir->mkpath;
    system( 'git', 'init', '-q', "$dir" ) == 0 or BAIL_OUT('git init failed');
    return $dir;
}

# Two repositories that cannot be mistaken for one another: the command runs
# from HERE and --dir points at THERE.
my $here  = git_repo( $tmp->child('skA') );
my $there = git_repo( $tmp->child('skB') );

sub skill_file {
    my ($tree) = @_;
    return $tree->child('.claude/skills/kanban-issues-karr-ticket/SKILL.md');
}

subtest 'the root placement is refused instead of writing into the wrong tree' => sub {
    my $r = run_karr( $here, '--dir', "$there",
                      'skill', 'install', '--agent', 'claude-code' );

    is $r->{exit}, 2, 'exit 2 -- a usage error, not a reported success (ADR 0002)'
        or diag "stderr: $r->{stderr}";
    like $r->{stderr}, qr/--dir/, 'the message names the option it refused';
    like $r->{stderr}, qr/karr skill install/,
        'and says how to install into another directory instead';
    is $r->{stdout}, '', 'nothing claiming an install happened';

    # The heart of #226: before the fix a file appeared in the tree the caller
    # was standing in, not the one they named -- and neither is right here.
    ok !skill_file($here)->exists,  'no skill was written into the current tree';
    ok !skill_file($there)->exists, 'and none into the tree --dir named either';
};

subtest 'every skill action refuses it the same way' => sub {
    for my $action (qw( install check update show )) {
        my $r = run_karr( $here, '--dir', "$there",
                          'skill', $action, '--agent', 'claude-code' );
        is $r->{exit}, 2, "skill $action: exit 2" or diag "stderr: $r->{stderr}";
        like $r->{stderr}, qr/--dir/, "skill $action: names the refused option";
        is $r->{stdout}, '', "skill $action: no answer on stdout";
    }

    # --global targets $HOME and never looks at a directory at all, so --dir is
    # just as meaningless there. One rule, both placements, every action.
    my $g = run_karr( $here, '--dir', "$there", 'skill', 'check', '--global',
                      '--agent', 'claude-code' );
    is $g->{exit}, 2, 'and with --global as well';

    ok !skill_file($here)->exists,  'still nothing written into the current tree';
    ok !skill_file($there)->exists, 'still nothing written into the named one';
};

subtest 'the placement behind the command stays an unknown option' => sub {
    # Never accepted, and this pins that the refusal above did not accidentally
    # turn it into a real option on the subcommand.
    my $r = run_karr( $here, 'skill', 'install',
                      '--dir', "$there", '--agent', 'claude-code' );
    is $r->{exit}, 2, 'exit 2, same as the root placement';
    like $r->{stderr}, qr/[Uu]nknown option/, 'rejected by MooX::Options itself';
    ok !skill_file($there)->exists, 'and nothing was written';
};

subtest 'the success message names the tree the file landed in' => sub {
    my $r = run_karr( $there, 'skill', 'install', '--agent', 'claude-code' );

    is $r->{exit}, 0, 'the ordinary install still works' or diag "stderr: $r->{stderr}";
    my $file = skill_file($there);
    ok $file->exists, 'the skill is installed under the current directory';

    # #226 point 3: `installed to .claude/skills/...` was true of every tree at
    # once, which is what made the wrong-tree install read like the right one.
    like $r->{stdout}, qr/\Qinstalled to $file\E/,
        'the message names the absolute path it wrote'
        or diag "stdout: $r->{stdout}";
    unlike $r->{stdout}, qr/^\S+\s+\S+\s+installed to \.claude/m,
        'not a relative path that fits every tree';

    # The same path is what --json hands the agents that parse it.
    my $j = run_karr( $there, 'skill', 'install', '--agent', 'claude-code', '--json' );
    is $j->{exit}, 0, '--json exits 0' or diag "stderr: $j->{stderr}";
    my $data = eval { decode_json( $j->{stdout} ) };
    ok $data, 'and prints JSON' or diag "stdout: $j->{stdout}";
    my ($entry) = grep { $_->{skill} eq 'kanban-issues-karr-ticket' } @{ $data || [] };
    is $entry->{path}, "$file", 'whose path field is absolute too';
};

subtest 'project-local means the current directory, repository or not' => sub {
    # Why --dir is refused rather than honoured: this command is board-less and
    # works where there is no repository to discover, so the seed of an upward
    # repository search cannot be its target. A later "fix" that routes the
    # project-local path through git_root breaks exactly this.
    my $plain = $tmp->child('no-repo');
    $plain->mkpath;
    my $r = run_karr( $plain, 'skill', 'install', '--agent', 'claude-code' );

    is $r->{exit}, 0, 'install outside any Git repository still succeeds'
        or diag "stderr: $r->{stderr}";
    ok skill_file($plain)->exists, 'and writes into the directory it was run from';
};
}

done_testing;
