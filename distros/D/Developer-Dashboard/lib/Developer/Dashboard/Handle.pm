package Developer::Dashboard::Handle;

use strict;
use warnings;

use Capture::Tiny qw(capture);
use Developer::Dashboard::PathIdentity qw(current_working_directory);
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::Config;
use Developer::Dashboard::JSON qw(json_decode);

our $VERSION = '6.57';

our $AUTOLOAD;

# new(%args)
# Builds a lazy runtime handle scoped to a working directory, matching the
# same layer discovery the dashboard/d2 CLI uses to resolve path aliases.
# Input: cwd => directory string (optional, defaults to the verified current
# working directory).
# Output: Developer::Dashboard::Handle object.
sub new {
    my ( $class, %args ) = @_;
    return bless { cwd => $args{cwd} // current_working_directory() }, $class;
}

# paths()
# Returns the resolved path-alias table for this handle's directory - the
# same aliases `d2 paths` prints: built-in runtime roots plus any
# custom alias added with `d2 path add`. In-process, no subprocess.
# Input: none.
# Output: hash reference of alias name => resolved directory path.
sub paths {
    my ($self) = @_;
    return $self->{_paths_cache} //= $self->_registry->all_path_aliases;
}

# run($subcommand, @args)
# Runs `d2 <subcommand> @args` exactly as it would run on the command
# line, for anything not covered by an in-process method such as paths().
# The explicit escape hatch for a subcommand genuinely spelled with an
# underscore (unreachable through the AUTOLOAD proxy chain per Q-107 in
# Handle::Proxy::_dispatch_name) or where a plain, non-chained call reads
# more clearly than d2->foo->bar->(...).
# Input: subcommand name string, list of further CLI arguments.
# Output: decoded Perl structure when stdout parses as JSON, otherwise the
#         raw trimmed stdout string. Dies (with stderr attached) on a
#         nonzero exit - a failed command never silently returns as if it
#         had succeeded.
sub run {
    my ( $self, $subcommand, @args ) = @_;
    die 'Missing subcommand' if !defined $subcommand || $subcommand eq '';

    # DD-670: system() sets the global $? - localize it here so a subprocess
    # call this sub makes never leaks a changed $? into the caller's scope.
    local $?;

    my ( $stdout, $stderr, $exit ) = capture {
        local $ENV{PATH} = $ENV{PATH};
        system( 'd2', $subcommand, @args );
    };
    $exit >>= 8;
    die "d2 $subcommand @args failed (exit $exit): $stderr"
      if $exit != 0;

    $stdout =~ s/\A\s+|\s+\z//g;
    return $stdout if $stdout eq '';

    my $decoded = eval { json_decode($stdout) };
    return $decoded if !$@ && ref($decoded);
    return $stdout;
}

# _registry()
# Builds (once per handle) the PathRegistry with configured named aliases
# registered, scoped to this handle's cwd - the same composition
# Developer::Dashboard::CLI::TableHelpers::build_paths + run_paths_command's
# alias-loading closure use.
# Input: none.
# Output: Developer::Dashboard::PathRegistry object.
sub _registry {
    my ($self) = @_;
    return $self->{_registry} //= do {
        my $home  = $ENV{HOME} || '';
        my @roots = grep { -d } map { "$home/$_" } qw(projects src work);
        my $paths = Developer::Dashboard::PathRegistry->new(
            home            => $home,
            cwd             => $self->{cwd},
            workspace_roots => \@roots,
            project_roots   => \@roots,
        );
        my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
        my $config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
        $paths->register_named_paths( $config->path_aliases );
        $paths;
    };
}

# AUTOLOAD($name, @args)
# Begins a lazy command chain. Returns a proxy that accumulates segments
# as each bareword method is called and shells out ONLY when the chain is
# terminated with a call - d2()->collector->list->() runs `dashboard
# collector list`. Nothing executes here: an un-terminated chain is inert in
# boolean, numeric and string context (owner decision Q-100), and there is no
# depth-1 special case, so a bare d2()->doctor is a proxy too (Q-101).
# Input: the method name Perl could not resolve, plus any arguments.
# Output: a Developer::Dashboard::Handle::Proxy.
sub AUTOLOAD {
    my $self = shift;
    my $name = $AUTOLOAD;
    $name =~ s/.*:://;
    return if $name eq 'DESTROY';
    return Developer::Dashboard::Handle::Proxy->_begin( $self, $name, @_ );
}

1;


package Developer::Dashboard::Handle::Proxy;

use strict;
use warnings;

# A deferred command chain. It exists so that d2()->foo->bar->() can mirror the
# CLI's own dispatch at arbitrary depth - the spaced form (`d2 foo bar`) for
# ordinary commands, the dotted form (`d2 foo.bar`) for a chain onto an
# installed skill: the first method call cannot know whether another is
# coming, so it must return something chainable rather than a value.
#
# THE THREE VALUE CONTEXTS ARE ALL DECLARED EXPLICITLY. Perl autogenerates a
# missing stringify from numify, so leaving q{""} out would silently replace the
# deliberately non-executing "d2 proxy: ..." text with a generated one - and the
# whole point of Q-100's answer is that a proxy must be obviously inert when
# printed. Declaring all three closes that hole at the source.
#
# fallback IS 1, NOT 0, and the difference cost a test. With 0 nothing is ever
# derived, so `$proxy eq ''` dies with "Operation eq: no method found" even
# though q{""} is right there - which broke an existing assertion that had every
# right to compare a stringifiable object. The risk fallback => 0 was reached for
# is already gone: it only mattered while q{""} might be absent, and it is not.
use overload
  '&{}'    => sub {
      my $self = shift;
      return sub {
          return $self->_execute(@_);
      };
  },
  q{""}    => sub { my $self = shift; return 'd2 proxy: ' . join '.', @{ $self->{segments} } },
  '0+'     => sub { return 0 },
  'bool'   => sub { return 1 },
  fallback => 1;

our $AUTOLOAD;

# _dispatch_name($name)
# Translates one Perl method name into the CLI's spelling by rewriting
# underscores as hyphens (Q-107).
# Input:  one segment, as the caller typed it.
# Output: the segment as the command line spells it.
#
# WHY THIS IS NOT COSMETIC. A Perl method name cannot contain a hyphen, and
# hyphens are the ordinary way shell commands are named - so without this
# rewrite the entire hyphenated half of the CLI is simply unreachable through
# d2()->foo->bar, no matter how the chain is written.
#
# THE ACCEPTED COST, recorded here so it is not later rediscovered as a bug: a
# command genuinely spelled with an underscore can no longer be reached through
# the chained form. That was stated in the option the owner chose. run() is
# unaffected and remains the way to name such a command verbatim.
sub _dispatch_name {
    my ($name) = @_;
    $name =~ tr/_/-/;
    return $name;
}

# _begin($handle, $name, @args)
# Starts a chain from a Handle. Input: the owning handle, the first segment,
# and any arguments. Output: a new proxy carrying one segment.
#
# The segment is translated HERE, at capture, rather than when the chain is
# finally joined - so {segments} always holds what will actually be dispatched,
# and the stringification a developer sees while debugging names a command that
# exists rather than the one they typed.
sub _begin {
    my ( $class, $handle, $name, @args ) = @_;
    return bless { handle => $handle, segments => [ _dispatch_name($name) ], args => [@args] }, $class;
}

# AUTOLOAD($name, @args)
# Appends one segment and returns a NEW proxy, so a chain can be branched or
# held without one call mutating another's accumulated path.
# Input: the method name, plus any arguments. Output: a new proxy.
#
# Proxy has no DESTROY of its own, so a chain that goes out of scope
# un-terminated reaches AUTOLOAD with the name DESTROY; that must be inert and
# never become a chain segment, hence the guard below.
sub AUTOLOAD {
    my $self = shift;
    my $name = $AUTOLOAD;
    $name =~ s/.*:://;
    return if $name eq 'DESTROY';
    return bless {
        handle   => $self->{handle},
        segments => [ @{ $self->{segments} }, _dispatch_name($name) ],
        args     => [ @{ $self->{args} }, @_ ],
    }, ref $self;
}

# _execute(@args)
# Terminates the chain and hands it to Handle::run, which shells out through
# the real entrypoint and so gets layered hook execution for free. The form
# dispatched depends on the first segment (R501): the switchboard resolves a
# dotted token as a skill command only, so a chain onto an installed skill
# keeps the dotted form (`d2 example-skill.hello`), while any other chain
# dispatches its segments as separate argv words, the spaced form the CLI
# accepts for multi-word built-ins (`d2 collector list`). A single-segment
# chain is the same under either form.
# Input: any further arguments. Output: whatever run() returns.
sub _execute {
    my ( $self, @args ) = @_;
    my @segments = @{ $self->{segments} };
    my @cli_args = _cli_args( @{ $self->{args} }, @args );
    return $self->{handle}->run( ( join '.', @segments ), @cli_args )
      if @segments < 2 || $self->_first_segment_is_installed_skill;
    return $self->{handle}->run( @segments, @cli_args );
}

# _first_segment_is_installed_skill()
# Reports whether the chain's first segment names an installed skill, using
# the switchboard's own source of truth: SkillManager->get_skill_path over
# the handle's path registry, the same lookup bin/d2's
# _skill_dotted_command_parts performs before it accepts a dotted token as
# a skill command. A word that is neither a built-in nor an installed skill
# does not resolve here, so its chain takes the spaced form too.
# Input: none. Output: boolean.
sub _first_segment_is_installed_skill {
    my ($self) = @_;
    require Developer::Dashboard::SkillManager;
    my $manager = Developer::Dashboard::SkillManager->new( paths => $self->{handle}->_registry );
    return $manager->get_skill_path( $self->{segments}[0], include_disabled => 1 ) ? 1 : 0;
}

# _cli_args(@args)
# Translates a Perl named-argument list into CLI flag form (DD-739):
# d2()->somecmd(arg1 => 1) reaches the CLI as `dashboard somecmd --arg1 1`.
# Input: the chain's accumulated args plus the terminator's own args, combined.
# Output: a CLI-ready argv list.
#
# WHY ARITY IS THE ONLY LINE THAT CAN BE DRAWN. Perl cannot itself tell
# ('arg1' => 1) apart from ('arg1', 1) at runtime - the fat comma is pure
# syntax, both are the identical two-element list. So this cannot ask "was
# this written with =>" and must instead ask a question it CAN answer: does
# the list divide evenly into pairs? An ODD-length list can never be a
# complete set of pairs, so it is passed through verbatim as positional
# arguments - which is also why run() itself is untouched: it is the escape
# hatch for a command that genuinely needs positional arguments, translated
# or not. This is translation, not execution, exactly as the card that asked
# for it says - run() still does the one real shell-out either way.
sub _cli_args {
    my (@args) = @_;
    return @args if @args % 2;
    my @cli;
    while (@args) {
        my ( $key, $value ) = splice( @args, 0, 2 );
        push @cli, "--$key", $value;
    }
    return @cli;
}

package Developer::Dashboard::Handle;

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Developer::Dashboard::Handle - in-process proxy for the dashboard/d2 CLI

=head1 VERSION
6.39

=head1 PURPOSE

Gives Perl code a single-line way to reach the same runtime the
C<d2>/C<d2> command line resolves, instead of hand-building a
L<Developer::Dashboard::PathRegistry>, L<Developer::Dashboard::FileRegistry>,
and L<Developer::Dashboard::Config> to answer one question such as a
configured path alias.

=head1 WHY IT EXISTS

Filed after the project's owner asked directly (over the project's Telegram
bridge) for a shorter Perl equivalent of C<d2 path resolve NAME>, then
widened the request to cover any d2 subcommand: "Anything I can run
with d2 on bash [...] I am expecting the d2() subroutine can do the same."
C<paths()> answers the original, narrower ask in-process (no subprocess,
since path aliases are cheap to resolve directly against the registry);
C<run()> and C<AUTOLOAD> answer the widened one by shelling out to the real
CLI for everything else, which is the only way to reach the full command
surface without reimplementing it.

=head1 WHEN TO USE

From any Perl script or module in this project (or one with this
distribution installed) that needs a configured path alias, or the output of
any other C<d2> subcommand, without forking a subprocess by hand and
parsing its output itself.

=head1 HOW TO USE

    use Developer::Dashboard;

    my $foo = d2->paths->{foo};              # fast, in-process

    # A bareword method starts a LAZY chain. Nothing runs until the chain is
    # terminated with a call - the trailing ->().
    my $out = d2->doctor->();                # shells to `d2 doctor`
    my $lst = d2->collector->list->();       # shells to `d2 collector list`

    # Un-terminated, a chain is inert and says so if you print it:
    print d2->collector->list;               # "d2 proxy: collector.list"

    my $res = d2->run( 'tira.ticket.show', '--ref', 'DD-726' );
                                             # run() still takes its words separately

    # NAMED ARGUMENTS translate to CLI flags (DD-739): an EVEN-length
    # argument list is treated as complete key => value pairs.
    my $out = d2->somecmd( arg1 => 1 )->(); # shells to `dashboard somecmd --arg1 1`

    # An ODD-length (single, or any unpaired) argument list can never be
    # complete pairs, so it passes through unchanged as a positional
    # argument instead - Perl cannot itself tell ('a' => 'b') apart from
    # ('a', 'b') at runtime, so arity is the only question this can answer.
    my $del = d2->path->del('myalias')->(); # shells to `d2 path del myalias`

C<d2()> (exported by L<Developer::Dashboard>) memoizes one handle per working
directory, so repeated calls from the same directory reuse the same
registry rather than rebuilding it.

=head1 WHAT USES IT

Nothing in the shipped CLI itself - this is a convenience entrypoint for
external Perl code (scripts, other distributions) that embeds this one.
L<Developer::Dashboard::CLI::Paths> and the rest of the CLI continue to
build their own registries directly, unchanged by this module.

=head1 EXAMPLES

    use Developer::Dashboard;

    # A custom alias added with `d2 path add reports /var/reports`:
    my $dir = d2->paths->{reports};   # '/var/reports'

    # UNDERSCORES BECOME HYPHENS in every segment, because a Perl method name
    # cannot contain a hyphen and hyphenated commands are the shell's normal
    # spelling. Without the rewrite that half of the CLI is unreachable here.
    my $out = d2->foo->bar->soemthing_executable->();  # `dashboard foo bar soemthing-executable`

    # The cost of that rewrite: a command genuinely spelled with an underscore
    # cannot be named through the chain. Use run() for those - it is verbatim.
    my $verbatim = d2->run('an_underscored_command');

    # Anything else the CLI can do - remember the terminating ->():
    my $version_text = d2->version->();

    # Arbitrary depth, dispatched as separate words like the CLI itself:
    my $out = d2->foo->bar->zzz->();  # `dashboard foo bar zzz`

=cut
