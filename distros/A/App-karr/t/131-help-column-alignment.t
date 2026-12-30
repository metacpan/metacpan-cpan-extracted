#!/usr/bin/env perl
# The help and flag surface that needs no repository: column alignment, the
# command names listed (k19), --version (k272) and shell completion (k277).
# Each was a file of its own (k402).
use strict;
use warnings;
use Test::More;
use lib 't/lib';

#### from t/131-help-column-alignment.t ####
{
  package T131;
  use Test::More;

use TestKarr qw( run_karr );
use File::Temp qw( tempdir );

# Regression test: the COMMANDS block of `karr --help` must line its
# descriptions up in one column.
#
# App::karr::_print_help used to render each row with
#
#     sprintf "  %-*s  %s\n", $max, colored($cmd->[0], 'cyan'), $cmd->[1]
#
# and %-*s pads to the length of the string it is handed -- which for a
# coloured name includes the ANSI escapes Term::ANSIColor wrapped around it.
# Those escapes are ~9 characters on their own, so every argument was already
# wider than $max and the field never padded at all: the descriptions came out
# ragged, one space after each command name.
#
# The catch for a test is that Term::ANSIColor's colored() returns the text
# UNCHANGED when NO_COLOR / ANSI_COLORS_DISABLED is set, so a help test that
# only ever runs with colour off sees perfectly aligned output and cannot fail.
# This test therefore renders the help twice -- once forced plain, once with
# colour forced on -- and pins:
#
#   * both renderings align their descriptions on a single column, and
#   * the coloured rendering, once the escapes are stripped, is byte-identical
#     to the plain one (colour must change nothing about the layout).
#
# RED before the visible-width padding fix (coloured rendering ragged), GREEN
# after.

# --help needs no board and no repo; run it from a throwaway cwd anyway so
# nothing can reach the developer's real board.
my $TMP = tempdir( CLEANUP => 1 );

# In-process (t/lib/TestKarr.pm, k402). %env values of undef mean "unset for
# this run".
sub _help {
    my (%env) = @_;
    local $ENV{NO_COLOR};
    local $ENV{ANSI_COLORS_DISABLED};
    for my $k (qw( NO_COLOR ANSI_COLORS_DISABLED )) {
        if ( defined $env{$k} ) { $ENV{$k} = $env{$k} }
        else                    { delete $ENV{$k} }
    }
    return run_karr( $TMP, '--help' );
}

# Both renderings, once each, for all the subtests below.
my $PLAIN = _help( NO_COLOR => 1, ANSI_COLORS_DISABLED => 1 );
my $COLOR = _help( NO_COLOR => undef, ANSI_COLORS_DISABLED => undef );

sub _strip { my ($s) = @_; $s =~ s/\x1b\[[0-9;]*m//g; return $s }

# Pull the "  <command>  <description>" rows out of the COMMANDS section of an
# already-uncoloured help text. Returns a list of [ name, description-column ].
sub _command_rows {
    my ($plain) = @_;
    my @rows;
    my $in;
    for my $line ( split /\n/, $plain ) {
        if ( $line =~ /^COMMANDS:/ ) { $in = 1; next }
        next unless $in;
        last if $line =~ /^\S/ || $line eq '';
        if ( $line =~ /^(\s+)(\S+)(\s+)(\S.*)$/ ) {
            push @rows, [ $2, length($1) + length($2) + length($3) ];
        }
    }
    return @rows;
}

sub _assert_aligned {
    my ( $plain, $label ) = @_;
    my @rows = _command_rows($plain);

    cmp_ok( scalar @rows, '>=', 20,
        "$label: COMMANDS block parsed (found " . scalar(@rows) . " commands)" );

    my %cols;
    $cols{ $_->[1] }++ for @rows;
    is( scalar keys %cols, 1,
        "$label: every description starts on the same column" )
        or diag(
        "description columns seen: "
            . join( ', ', map { "$_ (x$cols{$_})" } sort { $a <=> $b } keys %cols )
            . "\nrows: "
            . join( ', ', map { "$_->[0]=>$_->[1]" } @rows ) );

    # And the column is the one the dynamic $max in _print_help implies:
    # two spaces of indent + longest command name + two spaces of gutter.
    my $longest = 0;
    for (@rows) { $longest = length $_->[0] if length $_->[0] > $longest }
    my ($col) = keys %cols;
    is( $col, 2 + $longest + 2,
        "$label: column derives from the longest command name (no magic width)" );

    return;
}

subtest 'help aligns with colour disabled' => sub {
    my $rv = $PLAIN;
    is( $rv->{exit}, 0, 'karr --help exits 0' ) or diag $rv->{stderr};
    unlike( $rv->{stdout}, qr/\x1b\[/,
        'no ANSI escapes emitted under NO_COLOR' );
    _assert_aligned( $rv->{stdout}, 'plain' );
};

subtest 'help aligns with colour enabled (the case the old %-*s got wrong)' => sub {
    my $rv = $COLOR;
    is( $rv->{exit}, 0, 'karr --help exits 0' ) or diag $rv->{stderr};

    # If this fails the rest of the subtest is vacuous -- the whole point is to
    # measure a rendering that actually carries escapes.
    like( $rv->{stdout}, qr/\x1b\[36m/,
        'command names really are coloured (test is not silently plain)' );

    _assert_aligned( _strip( $rv->{stdout} ), 'coloured' );
};

subtest 'colour changes nothing but the escapes' => sub {
    my $plain   = $PLAIN->{stdout};
    my $colored = $COLOR->{stdout};

    isnt( $plain, $colored, 'the two renderings do differ before stripping' );
    is( _strip($colored), $plain,
        'stripped coloured help is byte-identical to the plain help' );
};


# k19 (once t/47) and the view alias (once t/view-alias): which names the help
# lists.
subtest 'the help lists log, agent-name and show, and no second spelling' => sub {
    my $plain = _strip( $PLAIN->{stdout} );
    like( $plain, qr/^\s*log\b/m, 'help lists the log command' );
    like( $plain, qr/Show activity log/, 'with its description' );
    like( $plain, qr/^\s*agent-name\b/m,
        'help lists AgentName under its canonical dashed spelling' );
    unlike( $plain, qr/^\s*agentname\b/m,
        'and not under the internal undashed key' );
    like( $plain, qr/^\s*show\b/m, 'help lists the show command' );
    unlike( $plain, qr/^\s*view\b/m,
        'and not the view alias as its own command' );
};
}

#### from t/272-version-flag.t ####
{
  package T272;
  use Test::More;

use TestKarr qw( run_karr );
use File::Temp qw( tempdir );

use App::karr;

# Ticket #272: `karr --version` prints "karr <version>" on standard output and
# exits 0. It is a flag only -- there is no `version` subcommand -- and it must
# answer before any board discovery, so it works in a plain directory with no
# repository at all.

# $TMP is a plain directory, not a git repository: every subtest below runs
# from it, so a version flag that needed a board or a repository would fail
# here instead of passing.
my $TMP = tempdir( CLEANUP => 1 );

subtest 'karr --version prints karr <version> and exits 0' => sub {
  my $rv = run_karr( $TMP, '--version' );
  is( $rv->{exit}, 0, 'karr --version exits 0' ) or diag $rv->{stderr};
  is( $rv->{stdout}, "karr $App::karr::VERSION\n",
    'stdout is exactly "karr <version>"' );
  is( $rv->{stderr}, '', 'nothing on stderr' );
};

subtest 'karr --help lists --version under OPTIONS' => sub {
  my $rv = run_karr( $TMP, '--help' );
  is( $rv->{exit}, 0, 'karr --help exits 0' ) or diag $rv->{stderr};
  ( my $plain = $rv->{stdout} ) =~ s/\x1b\[[0-9;]*m//g;
  like( $plain, qr/^  --version\s+Print the karr version and exit$/m,
    'help lists --version under OPTIONS' );
};
}

#### from t/277-completion.t ####
{
  package T277;
  use Test::More;

use TestKarr ();

# Ticket #277: `karr completion bash|zsh|fish` -- a static shell completion
# script, built by App::karr::Cmd::Completion from the command table in
# App::karr (lib/App/karr.pm's @COMMANDS) and each command class's own
# MooX::Options declarations. "Static" is the point: the script must never
# invoke karr itself at completion time (Completion.pm's own DESCRIPTION).
#
# This file's own run_karr never chdirs (there is no repository to isolate --
# completion needs none, like `karr skill`; see t/80-skill-show-json.t), so
# '.' is passed as the cwd.

sub run_karr {
    my (@argv) = @_;
    return TestKarr::run_karr( '.', @argv );
}

# Comments are allowed to mention `karr completion bash` as prose --
# Completion.pm's own header does, backticks included -- but no line that is
# not a comment may shell out to karr live: a command substitution or backtick
# call would defeat the whole "never invokes karr at completion time" promise.
sub _never_calls_karr_live {
    my ($script) = @_;
    my $body = join "\n", grep { !/^\s*#/ } split /\n/, $script;
    return $body !~ /[\$`]\(?\s*karr\b/;
}

my %markers = (
    bash => [ qr/^_karr\(\) \{/m,   qr/^complete -F _karr karr$/m ],
    zsh  => [ qr/^#compdef karr$/m, qr/^compdef _karr karr$/m ],
    fish => [ qr/^complete -c karr -f$/m ],
);

for my $shell (qw( bash zsh fish )) {
    subtest "karr completion $shell" => sub {
        my $rv = run_karr( 'completion', $shell );
        is( $rv->{exit}, 0, 'exits 0' ) or diag $rv->{stderr};
        ok( length $rv->{stdout}, 'prints a non-empty script' );

        like( $rv->{stdout}, $_, "looks like a $shell completion script" )
            for @{ $markers{$shell} };

        ok( _never_calls_karr_live( $rv->{stdout} ),
            'never shells out to karr at completion time' );
    };
}

subtest 'bash, zsh and fish: at least one hyphenated option name' => sub {
    # The root's own options (App::karr::Role::Color's --no-color among them)
    # are embedded unconditionally, regardless of which subcommand a caller is
    # completing. bash and fish always did; zsh's _zsh_script now does too,
    # emitting them via _arguments in both root branches (CURRENT == 2 and the
    # no-subcommand-yet fallback) the same way bash and fish embed theirs. The
    # generated script is static text, so no zsh binary is needed to check it.
    for my $shell (qw( bash zsh fish )) {
        my $rv = run_karr( 'completion', $shell );
        like( $rv->{stdout}, qr/--no-color\b/,
            "$shell: names a hyphenated option (--no-color)" );
    }
};

subtest 'an unknown or missing shell is a usage error (exit 2)' => sub {
    my $missing = run_karr('completion');
    is( $missing->{exit}, 2, 'karr completion with no shell exits 2' )
        or diag $missing->{stderr};
    like( $missing->{stderr}, qr/^Usage: karr completion bash\|zsh\|fish$/m,
        'and says so' );

    my $unknown = run_karr( 'completion', 'powershell' );
    is( $unknown->{exit}, 2, 'karr completion powershell exits 2' )
        or diag $unknown->{stderr};
    like( $unknown->{stderr}, qr/^Usage error: unknown shell 'powershell'/m,
        'and names the unrecognised shell' );
};

subtest 'the generated script names the real commands and their options' => sub {
    # App::karr::Cmd::Completion::execute assigns _command_data's result to a
    # plain scalar before handing it to _bash_script/_zsh_script/_fish_script,
    # so _command_data has to return its list in LIST context -- its own last
    # statement is `return sort { ... } @out;`, and perlfunc is explicit that
    # sort()'s return value in scalar context is undefined (in practice,
    # undef). Calling it in scalar context silently empties every generated
    # script: no subcommand name and no subcommand's own options, in any of
    # the three shells. All three shells must also embed the root's own
    # options (see the hyphenated-option subtest above), zsh included.
    #
    # Extraction is deliberately narrow: each shell keeps its offered command
    # names in one recognisable construct, and only that construct is read
    # here -- a blanket /\bcreate\b/ over the whole script would "pass" on
    # nothing more than a doc string that happens to contain the word (fish's
    # own --done help text names "board"; bash's own comment names "list"),
    # which would mask a real regression behind an unrelated prose change.
    my %offered_commands = (
        bash => sub {
            my ($script) = @_;
            my ($list) = $script =~ /^\s*local commands="([^"]*)"/m;
            return defined $list ? split( ' ', $list ) : ();
        },
        zsh => sub {
            my ($script) = @_;
            my ($list) = $script =~ /^\s*names=\(\s*([^)]*)\)/m;
            return defined $list ? split( ' ', $list ) : ();
        },
        fish => sub {
            my ($script) = @_;
            return $script =~ /^complete -c karr -n '__fish_use_subcommand' -a '([^']+)'/mg;
        },
    );

    for my $shell (qw( bash zsh fish )) {
        my $rv = run_karr( 'completion', $shell );
        my @offered = $offered_commands{$shell}->( $rv->{stdout} );
        for my $cmd (qw( create list board show )) {
            ok( ( grep { $_ eq $cmd } @offered ), "$shell: offers the '$cmd' command" );
        }
    }
};
}

done_testing;
