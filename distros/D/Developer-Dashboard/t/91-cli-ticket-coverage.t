#!/usr/bin/env perl

use strict;
use warnings;
use utf8;

use Capture::Tiny qw(capture);
use Config;
use Test::More;
use Cwd qw(abs_path cwd);
use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use Errno qw(EACCES ENOENT);

use lib 'lib';
use lib 't/lib';

use Developer::Dashboard::CLI::Ticket qw(
  apply_ticket_status
  apply_workspace_environment
  apply_workspace_status
  build_ticket_plan
  build_workspace_plan
  list_sessions
  registered_workspace_dir
  resolve_ticket_request
  resolve_workspace_request
  run_ticket_command
  resolve_attach_runner
  run_workspace_command
  session_exists
  split_workspace_change_dir_args
  ticket_environment
  tmux_command
  workspace_environment
);
use Developer::Dashboard qw(spawn wait_process);
use Local::DevelCoverSwitch qw(devel_cover_switches);

# registered_workspace_dir() resolves these three at run time; load them here so
# the hermetic chdir below cannot strand a relative library path.
use Developer::Dashboard::Config      ();
use Developer::Dashboard::FileRegistry ();
use Developer::Dashboard::PathRegistry ();
use Developer::Dashboard::JSON qw(json_encode);

my $repo = abs_path('.');

# Warnings are fatal in this repository: collect any and assert none escaped.
my @warnings;
$SIG{__WARN__} = sub { push @warnings, $_[0]; return; };

# Hermetic runtime rooted at a temp home. Config layers resolve from the deepest
# .developer-dashboard directory at or above the invocation cwd, so move the
# process into the temp home before exercising any path-aware code.
my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME}                           = $home;
local $ENV{TMUX_TMPDIR}                    = $home;
local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = tempdir( CLEANUP => 1 );
chdir $home or die "Unable to chdir to $home: $!";

my $paths = Developer::Dashboard::PathRegistry->new(
    home            => $home,
    cwd             => $home,
    workspace_roots => [],
    project_roots   => [],
);
is( $paths->home, $home, 'the hermetic path registry is rooted at the temp home the module discovers through HOME' );

# write_file($path, $content)
# Creates any missing parent directories and writes one fixture file.
# Input: absolute file path and file body.
# Output: the file path.
sub write_file {
    my ( $path, $content ) = @_;
    make_path( dirname($path) );
    open my $fh, '>', $path or die "Unable to write $path: $!";
    print {$fh} $content;
    close $fh or die "Unable to close $path: $!";
    return $path;
}

# write_stub_command($path)
# Writes one silent, successful executable stub used to stand in for a real
# command found through PATH. Windows cannot start an extensionless sh
# script, so there the stub is a .bat file of the same base name, and no
# extensionless file is written for the command lookup to pick up instead.
# Input: absolute file path for the stub, without extension.
# Output: the path of the file actually written.
sub write_stub_command {
    my ($path) = @_;
    return write_file( "$path.bat", "\@exit /b 0\r\n" ) if $^O eq 'MSWin32';
    write_file( $path, "#!/bin/sh\nexit 0\n" );
    chmod 0755, $path or die "Unable to chmod $path: $!";
    return $path;
}

# write_perl_stub_command($path, $unix_body, $perl_body)
# Writes one command stand-in that needs real behaviour. Unix gets the given
# script body as the executable at $path. Windows cannot start a script by
# its shebang, so there the stand-in is a .bat launcher that hands its argv
# to a Perl script with the same behaviour and passes the exit status back;
# $path itself is not written, so a command lookup finds only the launcher.
# Input: absolute stub path, Unix script text, equivalent Perl source (the
# Unix text is reused when no Perl source is given, for Perl-bodied stubs).
# Output: the path a caller must launch (the .bat launcher on Windows).
sub write_perl_stub_command {
    my ( $path, $unix_body, $perl_body ) = @_;
    if ( $^O eq 'MSWin32' ) {
        write_file( "$path.stub.pl", defined $perl_body ? $perl_body : $unix_body );
        return write_file( "$path.bat", qq{\@"$^X" "$path.stub.pl" %*\r\n\@exit /b %ERRORLEVEL%\r\n} );
    }
    write_file( $path, $unix_body );
    chmod 0755, $path or die "Unable to chmod $path: $!";
    return $path;
}

# error_from($code)
# Runs one coderef and returns the exception it raised.
# Input: coderef.
# Output: exception string, or empty string when the coderef returned normally.
sub error_from {
    my ($code) = @_;
    my $ok = eval { $code->(); 1 };
    return $ok ? '' : "$@";
}

# tmux_stub($dispatch)
# Builds a tmux runner stand-in that answers each argv from one dispatch
# coderef, defaulting every field the dispatch omits to a silent success.
# Input: coderef receiving the tmux argv list and returning a partial result.
# Output: coderef carrying the module's tmux runner signature.
sub tmux_stub {
    my ($dispatch) = @_;
    return sub {
        my (%args) = @_;
        my $reply = $dispatch->( @{ $args{args} } ) || {};
        return { exit_code => 0, stdout => '', stderr => '', %{$reply} };
    };
}

# ok_tmux()
# Builds a tmux runner stand-in that succeeds silently for every argv.
# Input: none.
# Output: tmux runner coderef.
sub ok_tmux { return tmux_stub( sub { return {} } ) }

# test_path(@dirs)
# Builds a restricted PATH from the given fixture directories. On Windows the
# System32 directory stays on it, because the product itself needs icacls and
# cmd.exe from there; it holds no tmux and no d2, so the restriction the
# tests rely on is unchanged.
# Input: ordered list of directories.
# Output: PATH string joined with the native separator.
sub test_path {
    my (@dirs) = @_;
    push @dirs, File::Spec->catdir( $ENV{SystemRoot} || 'C:\\Windows', 'System32' ) if $^O eq 'MSWin32';
    return join $Config{path_sep}, @dirs;
}

# unavailable_entrypoint_ok($code, $pattern, $name)
# Asserts how a Docker Compose run reports an entrypoint that cannot be
# started. On Unix the failed start is a -1 status and the product dies with
# the given message. Windows Perl reports a failed spawn differently: system
# returns exit status 255 after a "Can't spawn" warning and never -1, so the
# product returns exit code 255 there; that real contract is what is checked,
# and the expected spawn warning is taken out of the escaped-warnings list.
# Input: coderef running the product call, Unix error pattern, test name.
# Output: the test result.
sub unavailable_entrypoint_ok {
    my ( $code, $pattern, $name ) = @_;
    return like( error_from($code), $pattern, $name ) if $^O ne 'MSWin32';
    my $before = scalar @warnings;
    my $result = eval { $code->() };
    my $error  = $@;
    my @spawn_warnings = grep { /\ACan't spawn / } @warnings[ $before .. $#warnings ];
    @warnings = ( @warnings[ 0 .. $before - 1 ], grep { !/\ACan't spawn / } @warnings[ $before .. $#warnings ] );
    return is_deeply(
        [ ref($result) eq 'HASH' ? $result->{exit_code} : "died: $error", scalar @spawn_warnings ],
        [ 255, 1 ],
        $name,
    );
}

my $fake_bin  = File::Spec->catdir( $home, 'fakebin' );
my $dash_bin  = File::Spec->catdir( $home, 'dashbin' );
my $empty_bin = File::Spec->catdir( $home, 'emptybin' );
make_path($empty_bin);
write_stub_command( File::Spec->catfile( $fake_bin, 'tmux' ) );
my $dash_d2 = write_stub_command( File::Spec->catfile( $dash_bin, 'd2' ) );

my $ws_dir = File::Spec->catdir( $home, 'ws' );
write_file( File::Spec->catfile( $ws_dir, '.env' ), "WS_LAYER_KEY=layer\n" );
my $ws_env_file = File::Spec->catfile( abs_path($ws_dir), '.env' );

# --- split_workspace_change_dir_args ---------------------------------------

{
    like(
        error_from( sub { split_workspace_change_dir_args('nope') } ),
        qr/Workspace args must be an array reference/,
        'split_workspace_change_dir_args rejects a non-array argv container',
    );

    my ( $clean, $change_dir ) = split_workspace_change_dir_args( [ undef, 'DD-1', '-c' ] );
    is_deeply( $clean, [ undef, 'DD-1' ], 'split_workspace_change_dir_args passes an undefined argument through and strips -c' );
    is( $change_dir, 1, 'split_workspace_change_dir_args reports -c wherever it appears in argv' );

    my ( $plain, $no_change ) = split_workspace_change_dir_args( ['DD-1'] );
    is_deeply( $plain, ['DD-1'], 'split_workspace_change_dir_args leaves a plain workspace argv untouched' );
    is( $no_change, 0, 'split_workspace_change_dir_args reports no change-directory request by default' );
    my ( $docker_long_args, $docker_long_change, $docker_long ) = split_workspace_change_dir_args( [ '--docker', '-c', 'foobar' ] );
    is_deeply( $docker_long_args, ['foobar'], 'split_workspace_change_dir_args removes the long Docker option from workspace argv' );
    is( $docker_long_change, 1, 'split_workspace_change_dir_args retains -c with the long Docker option' );
    is( $docker_long, 1, 'split_workspace_change_dir_args enables Docker mode for --docker' );
    my ( $docker_build_args, $docker_build_change, $docker_build, $force_build ) =
      split_workspace_change_dir_args( [ 'foobar', '-d', '-C' ] );
    is_deeply( $docker_build_args, ['foobar'], 'split_workspace_change_dir_args strips Docker and uppercase build options' );
    is( $docker_build_change, 1, 'uppercase -C implies change-directory mode' );
    is( $docker_build, 1, 'uppercase -C can be combined with Docker mode' );
    is( $force_build, 1, 'uppercase -C opts into building a stopped workspace service' );
    my ( $docker_short_args, $docker_short_change, $docker_short ) = split_workspace_change_dir_args( [ 'foobar', '-d' ] );
    is_deeply( $docker_short_args, ['foobar'], 'split_workspace_change_dir_args removes the short Docker option from workspace argv' );
    is( $docker_short_change, 0, 'split_workspace_change_dir_args leaves -c disabled for plain Docker workspace requests' );
    is( $docker_short, 1, 'split_workspace_change_dir_args enables Docker mode for -d' );
}

# --- registered_workspace_dir ----------------------------------------------

{
    is( registered_workspace_dir( File::Spec->rootdir ), File::Spec->rootdir, 'registered_workspace_dir passes an absolute path straight through' );
    is( registered_workspace_dir('dd-ticket-unregistered-workspace'), '', 'registered_workspace_dir returns empty for a name no layer registers' );
}

{
    no warnings 'redefine';
    local *Developer::Dashboard::PathRegistry::resolve_dir = sub { die "unexpected resolver failure\n" };
    like(
        error_from( sub { registered_workspace_dir('bar.root') } ),
        qr/unexpected resolver failure/,
        'registered_workspace_dir propagates real path resolver errors instead of treating them as absent aliases',
    );
}

{
    my $skill_target = File::Spec->catdir( $home, 'skill-project' );
    my $skill_config = File::Spec->catfile( $home, '.developer-dashboard', 'skills', 'bar', 'config', 'config.json' );
    make_path($skill_target);
    write_file( $skill_config, json_encode( { path_aliases => { foo => $skill_target } } ) );

    is( registered_workspace_dir('bar.foo'), $skill_target,
        'registered_workspace_dir resolves a path alias qualified by its owning skill' );

    my $old_cwd = cwd();
    my $plan = run_workspace_command(
        args   => ['bar.foo'],
        tmux   => ok_tmux(),
        attach => sub { return { exit_code => 0 } },
    );
    is( $plan->{session}, 'bar.foo', 'workspace keeps the qualified skill alias as the tmux session name' );
    is( $plan->{cwd}, $skill_target, 'workspace alias starts the session in its resolved skill path without requiring -c' );
    chdir $old_cwd or die "Unable to restore cwd to $old_cwd: $!";
}

{
    my $skill_root = File::Spec->catdir( $home, '.developer-dashboard', 'skills', 'bar' );
    my $nested_root = File::Spec->catdir( $skill_root, 'skills', 'baz' );
    my $deep_root = File::Spec->catdir( $nested_root, 'skills', 'qux' );
    my $skill_target = File::Spec->catdir( $home, 'folder-project' );
    my $nested_target = File::Spec->catdir( $home, 'nested-folder-project' );
    my $deep_target = File::Spec->catdir( $home, 'deep-folder-project' );
    my $configured_target = File::Spec->catdir( $home, 'configured-folder-project' );
    make_path( $skill_target, $nested_target, $deep_target, $configured_target );
    write_file(
        File::Spec->catfile( $skill_root, 'lib', 'Folder.pm' ),
        "package Folder; sub __list__ { return qw(root collision); } sub root { return '$skill_target'; } sub collision { return '$skill_target'; } 1;\n",
    );
    write_file(
        File::Spec->catfile( $skill_root, 'config', 'config.json' ),
        json_encode( { path_aliases => { collision => $configured_target } } ),
    );
    write_file(
        File::Spec->catfile( $nested_root, 'lib', 'Folder.pm' ),
        "package Folder; sub __list__ { return qw(nested); } sub nested { return '$nested_target'; } 1;\n",
    );
    write_file(
        File::Spec->catfile( $deep_root, 'lib', 'Folder.pm' ),
        "package Folder; sub __list__ { return qw(leaf); } sub leaf { return '$deep_target'; } 1;\n",
    );

    for my $case (
        [ 'bar.root',       $skill_target,  'top-level skill Folder.pm alias' ],
        [ 'bar.baz.nested', $nested_target, 'nested skill Folder.pm alias' ],
        [ 'bar.baz.qux.leaf', $deep_target, 'deeper nested skill Folder.pm alias' ],
    ) {
        my ( $alias, $target, $label ) = @{$case};
        is( registered_workspace_dir($alias), $target, "registered_workspace_dir resolves $label" );
        my $old_cwd = cwd();
        my $plan = run_workspace_command(
            args   => [ $alias, '-c' ],
            tmux   => ok_tmux(),
            attach => sub { return { exit_code => 0 } },
        );
        is( $plan->{cwd}, $target, "workspace -c starts in the $label target" );
        chdir $old_cwd or die "Unable to restore cwd to $old_cwd: $!";
    }
    is( registered_workspace_dir('bar.collision'), $configured_target,
        'configured skill path aliases take precedence over same-named Folder.pm methods' );

    my $fake_bin = File::Spec->catdir( $home, 'fake-tmux-bin' );
    my $tmux_trace = File::Spec->catfile( $home, 'tmux.trace' );
    my $fake_tmux = File::Spec->catfile( $fake_bin, 'tmux' );
    write_perl_stub_command(
        $fake_tmux,
        "#!/bin/sh\nprintf '%s|%s\\n' \"\$PWD\" \"\$*\" >> \"\$TMUX_TRACE\"\n[ \"\$1\" = has-session ] && exit 1\nexit 0\n",
        <<'TMUX_TRACE_STUB',
use strict;
use warnings;
use Cwd ();
use File::Spec;
open my $fh, '>>', $ENV{TMUX_TRACE} or die "Unable to append $ENV{TMUX_TRACE}: $!";
print {$fh} File::Spec->canonpath( Cwd::getcwd() ) . '|' . join( ' ', @ARGV ) . "\n";
close $fh or die "Unable to close $ENV{TMUX_TRACE}: $!";
exit( ( defined $ARGV[0] && $ARGV[0] eq 'has-session' ) ? 1 : 0 );
TMUX_TRACE_STUB
    );
    {
        local $ENV{PATH} = join $Config{path_sep}, $fake_bin, $ENV{PATH};
        local $ENV{TMUX_TRACE} = $tmux_trace;
        my ( $stdout, $stderr, $exit ) = capture {
            system $^X, "-I" . File::Spec->catdir( $repo, 'lib' ),
              File::Spec->catfile( $repo, 'bin', 'd2' ),
              'workspace', 'bar.baz.qux.leaf', '-c';
            return $? >> 8;
        };
        is( $exit, 0, 'd2 workspace -c accepts a deepest nested skill Folder.pm alias through the public short entrypoint' );
        is( $stderr, '', 'public workspace alias resolution emits no error' );
        open my $trace_fh, '<', $tmux_trace or die "Unable to read $tmux_trace: $!";
        local $/;
        my $trace = <$trace_fh>;
        close $trace_fh or die "Unable to close $tmux_trace: $!";
        like( $trace, qr/\Q$deep_target\E\|new-session .* -c \Q$deep_target\E/s,
            'public workspace CLI creates its tmux session in the deepest Folder.pm target' );
    }
}

{
    local %ENV = %ENV;
    $ENV{HOME} = '';
    delete $ENV{USERPROFILE};
    delete $ENV{HOMEDRIVE};
    delete $ENV{HOMEPATH};
    like(
        error_from( sub { registered_workspace_dir('dd-ticket-unregistered-workspace') } ),
        qr/Missing home directory/,
        'registered_workspace_dir refuses to invent a path inventory when the environment carries no home directory',
    );
}

# --- resolve_workspace_request ---------------------------------------------

{
    local %ENV = %ENV;
    delete $ENV{WORKSPACE_REF};
    delete $ENV{TICKET_REF};

    like(
        error_from( sub { resolve_workspace_request( args => 'nope' ) } ),
        qr/Workspace args must be an array reference/,
        'resolve_workspace_request rejects a non-array argv container',
    );
    like(
        error_from( sub { resolve_workspace_request() } ),
        qr/Please specify a workspace name/,
        'resolve_workspace_request dies when neither argv, arguments, nor the environment name a workspace',
    );
    is( resolve_workspace_request( args => ['DD-1'] ), 'DD-1', 'resolve_workspace_request prefers the explicit argv workspace' );
    is(
        resolve_workspace_request( args => [''], env_workspace => '', env_ticket => 'DD-2' ),
        'DD-2',
        'resolve_workspace_request falls back to env_ticket when argv and env_workspace are both empty',
    );
}

{
    local %ENV = %ENV;
    $ENV{WORKSPACE_REF} = '';
    $ENV{TICKET_REF}    = 'DD-3';
    is(
        resolve_workspace_request( args => [''], env_workspace => '' ),
        'DD-3',
        'resolve_workspace_request falls back to TICKET_REF when every earlier source is empty',
    );
}

{
    local %ENV = %ENV;
    $ENV{WORKSPACE_REF} = '';
    $ENV{TICKET_REF}    = '';
    like(
        error_from( sub { resolve_workspace_request( args => [''], env_workspace => '', env_ticket => '' ) } ),
        qr/Please specify a workspace name/,
        'resolve_workspace_request treats a defined-but-empty value from every source as no workspace at all',
    );
}

# --- resolve_ticket_request ------------------------------------------------

{
    like(
        error_from( sub { resolve_ticket_request( args => 'nope' ) } ),
        qr/Ticket args must be an array reference/,
        'resolve_ticket_request rejects a non-array argv container',
    );
    like(
        error_from( sub { resolve_ticket_request() } ),
        qr/Please specify a ticket name/,
        'resolve_ticket_request dies when no argv list is supplied at all',
    );
    is( resolve_ticket_request( args => ['DD-1'] ), 'DD-1', 'resolve_ticket_request prefers the explicit argv ticket' );
    is( resolve_ticket_request( args => [''], env_ticket => 'DD-2' ), 'DD-2', 'resolve_ticket_request falls back to env_ticket for an empty argv ticket' );
    like(
        error_from( sub { resolve_ticket_request( args => [''], env_ticket => '' ) } ),
        qr/Please specify a ticket name/,
        'resolve_ticket_request rejects a defined-but-empty env_ticket fallback',
    );
}

# --- _workspace_env_files ---------------------------------------------------

{
    my @files = Developer::Dashboard::CLI::Ticket::_workspace_env_files( cwd => $ws_dir );
    is( $files[-1], $ws_env_file, '_workspace_env_files ends the ordered chain at the requested directory .env' );
}

{
    chdir $ws_dir or die "Unable to chdir to $ws_dir: $!";
    my @files = Developer::Dashboard::CLI::Ticket::_workspace_env_files( cwd => '' );
    is( $files[-1], $ws_env_file, '_workspace_env_files falls back to the process cwd for an empty cwd argument' );
    chdir $home or die "Unable to chdir to $home: $!";
}

{
    my @files = Developer::Dashboard::CLI::Ticket::_workspace_env_files( cwd => 'dd/ticket/no/such/dir' );
    is_deeply( \@files, [], '_workspace_env_files stops walking once an unresolvable relative path bottoms out at the current directory' );
}

{
    # The shared current-directory lookup can return undef when the process
    # working directory cannot be resolved; do not walk an undefined path.
    local *Developer::Dashboard::CLI::Ticket::current_working_directory = sub { return undef };
    my @files = Developer::Dashboard::CLI::Ticket::_workspace_env_files();
    is_deeply( \@files, [], '_workspace_env_files returns nothing when the process cwd cannot be resolved' );
}

# --- workspace_environment / ticket_environment ----------------------------

{
    like( error_from( sub { workspace_environment(undef) } ), qr/Workspace name is required/, 'workspace_environment rejects an undefined workspace name' );
    like( error_from( sub { workspace_environment('') } ),    qr/Workspace name is required/, 'workspace_environment rejects an empty workspace name' );

    my $env = workspace_environment( 'DD-1', cwd => $ws_dir );
    is( $env->{WORKSPACE_REF}, 'DD-1',        'workspace_environment seeds WORKSPACE_REF from the workspace name' );
    is( $env->{OB},            'origin/DD-1', 'workspace_environment seeds the origin branch alias' );
    ok( !exists $env->{LC_CTYPE}, 'workspace_environment leaves the terminal character locale unchanged' );
    is( $env->{WS_LAYER_KEY},  'layer',       'workspace_environment overlays the layered .env chain for the requested cwd' );
    like( $env->{DEVELOPER_DASHBOARD_WORKSPACE_ENV_KEYS}, qr/\bWS_LAYER_KEY\b/, 'workspace_environment records the layered env keys for later session refresh' );

    my $default_cwd_env = workspace_environment('DD-2');
    is( $default_cwd_env->{B}, 'DD-2', 'workspace_environment defaults to the process cwd when no cwd is supplied' );

    my $empty_cwd_env = workspace_environment( 'DD-3', cwd => '' );
    is( $empty_cwd_env->{B}, 'DD-3', 'workspace_environment treats an empty cwd argument as the process cwd' );
}

{
    like( error_from( sub { ticket_environment(undef) } ), qr/Ticket name is required/, 'ticket_environment rejects an undefined ticket name' );
    like( error_from( sub { ticket_environment('') } ),    qr/Ticket name is required/, 'ticket_environment rejects an empty ticket name' );

    my $env = ticket_environment( 'DD-4', cwd => $ws_dir );
    is( $env->{TICKET_REF}, 'DD-4', 'ticket_environment seeds the legacy TICKET_REF value' );
    ok( !exists $env->{WORKSPACE_REF},                          'ticket_environment drops the workspace-only reference' );
    ok( !exists $env->{LC_CTYPE},                                'ticket_environment does not force the Docker workspace locale' );
    ok( !exists $env->{DEVELOPER_DASHBOARD_WORKSPACE_ENV_KEYS}, 'ticket_environment drops the workspace-only env key manifest' );
}

# --- tmux_command -----------------------------------------------------------

{
    local $ENV{TMUX_TMPDIR};
    delete $ENV{TMUX_TMPDIR};
    is(
        Developer::Dashboard::CLI::Ticket::_tmux_socket_directory(
            tmpdir   => $home,
            fallback => $home,
            is_writable => '',
        ),
        undef,
        '_tmux_socket_directory treats an empty injected permission checker as the default check',
    );
    is(
        Developer::Dashboard::CLI::Ticket::_tmux_socket_directory(
            tmpdir   => $home,
            fallback => $home,
            is_writable => 0,
        ),
        undef,
        '_tmux_socket_directory treats a false injected permission checker as the default check',
    );
    is(
        Developer::Dashboard::CLI::Ticket::_tmux_socket_directory(
            tmpdir   => File::Spec->catdir( $home, 'missing-tmux-default-dir' ),
            fallback => $home,
        ),
        $home,
        '_tmux_socket_directory uses its real writable check and falls back for an unavailable tmpdir',
    );
    local $ENV{TMUX_TMPDIR} = '';
    is(
        Developer::Dashboard::CLI::Ticket::_tmux_socket_directory(
            tmpdir   => $home,
            fallback => $home,
        ),
        undef,
        '_tmux_socket_directory treats an empty TMUX_TMPDIR as unset',
    );
    delete $ENV{TMUX_TMPDIR};
    is(
        Developer::Dashboard::CLI::Ticket::_tmux_socket_directory(
            tmpdir      => '/tmp',
            fallback    => $home,
            is_writable => sub { return $_[0] eq $home },
        ),
        $home,
        '_tmux_socket_directory selects a writable fallback when the default temp directory is unavailable',
    );
    is(
        Developer::Dashboard::CLI::Ticket::_tmux_socket_directory(
            tmpdir      => '/tmp',
            fallback    => '/dev/shm',
            is_writable => sub { return $_[0] eq '/tmp' },
        ),
        undef,
        '_tmux_socket_directory leaves tmux on its default when /tmp is writable',
    );
    local $ENV{TMUX_TMPDIR} = '/run/user/1000';
    is(
        Developer::Dashboard::CLI::Ticket::_tmux_socket_directory(
            is_writable => sub { die 'the explicit environment path must be respected' },
        ),
        '/run/user/1000',
        '_tmux_socket_directory preserves an explicitly configured TMUX_TMPDIR',
    );
    local $ENV{TMUX_TMPDIR};
    delete $ENV{TMUX_TMPDIR};
    like(
        error_from( sub {
            Developer::Dashboard::CLI::Ticket::_tmux_socket_directory(
                tmpdir      => '/tmp',
                fallback    => '/dev/shm',
                is_writable => sub { return 0 },
            );
        } ),
        qr/tmux cannot write.*no writable socket directory is available/s,
        '_tmux_socket_directory reports when neither the default nor fallback directory is writable',
    );
    like(
        error_from( sub {
            Developer::Dashboard::CLI::Ticket::_tmux_socket_directory(
                tmpdir      => '/tmp',
                fallback    => File::Spec->catdir( $home, 'missing-tmux-socket-dir' ),
                is_writable => sub { return 0 },
            );
        } ),
        qr/tmux cannot write.*no writable socket directory is available/s,
        '_tmux_socket_directory refuses a missing fallback directory',
    );
    like(
        error_from( sub {
            Developer::Dashboard::CLI::Ticket::_tmux_socket_directory(
                is_writable => 'not a code reference',
            );
        } ),
        qr/tmux socket directory writable check must be a code reference/,
        '_tmux_socket_directory validates an injected writable check',
    );
}

{
    # The test simulates tmux with a private socket directory. Darwin has
    # no /dev/shm fallback when the default /tmp probe reports unwritable.
    local $ENV{TMUX_TMPDIR} = $home;
    like( error_from( sub { tmux_command( args => 'nope' ) } ), qr/tmux args must be an array reference/, 'tmux_command rejects a non-array argv container' );

    local $ENV{PATH} = test_path($fake_bin);
    my $bare = tmux_command();
    is( $bare->{exit_code}, 0,  'tmux_command runs tmux with no arguments when none are supplied' );
    is( $bare->{stdout},    '', 'tmux_command captures stdout from the tmux process' );
    is( $bare->{stderr},    '', 'tmux_command captures stderr from the tmux process' );

    my $versioned = tmux_command( args => ['-V'] );
    is( $versioned->{exit_code}, 0, 'tmux_command reports the exit status of an explicit tmux argv' );

    my $tmpdir_probe_bin = File::Spec->catdir( $home, 'tmux-tmpdir-probe-bin' );
    make_path($tmpdir_probe_bin);
    my $tmpdir_probe = File::Spec->catfile( $tmpdir_probe_bin, 'tmux' );
    write_perl_stub_command( $tmpdir_probe, "#!$^X\nprint defined \$ENV{TMUX_TMPDIR} ? \$ENV{TMUX_TMPDIR} : 'unset';\n" );
    {
        no warnings 'redefine';
        local $ENV{PATH} = test_path($tmpdir_probe_bin);
        local *Developer::Dashboard::CLI::Ticket::_tmux_socket_directory = sub { return '/dev/shm' };
        my $tmpdir = tmux_command(
            args => ['probe'],
        );
        is( $tmpdir->{stdout}, '/dev/shm', 'tmux_command passes the selected writable socket directory to tmux' );
        is( $ENV{TMUX_TMPDIR}, $home,
            'tmux_command restores the caller socket directory after the child returns' );
    }

    # DD-597: system() above mutates the caller's global $? as a side effect;
    # without a guard at the sub's entry that stays set in the caller's
    # process after this sub returns, regardless of the exit code already
    # captured in this sub's own return value.
    $? = 12 << 8;    ## no critic (Variables::RequireLocalizedPunctuationVars)
    tmux_command();
    is( $? >> 8, 12, 'tmux_command does not leak its own subprocess status into the caller global $?' );
}

# --- _tmux_stdout -----------------------------------------------------------

{
    local $ENV{TMUX_TMPDIR} = $home;
    local $ENV{PATH} = test_path($fake_bin);
    is( scalar Developer::Dashboard::CLI::Ticket::_tmux_stdout(), '', '_tmux_stdout defaults to the real tmux runner and an empty argv' );
}

is(
    scalar Developer::Dashboard::CLI::Ticket::_tmux_stdout(
        tmux => tmux_stub( sub { return { stdout => "value\r\n" } } ),
        args => ['show-options'],
    ),
    'value',
    '_tmux_stdout trims the trailing newline from a successful tmux read',
);
is(
    scalar Developer::Dashboard::CLI::Ticket::_tmux_stdout(
        tmux => tmux_stub( sub { return { exit_code => 3, stdout => "ignored\n" } } ),
        args => ['show-options'],
    ),
    undef,
    '_tmux_stdout discards stdout when tmux exits non-zero',
);
is(
    scalar Developer::Dashboard::CLI::Ticket::_tmux_stdout(
        tmux => tmux_stub( sub { return { stdout => undef } } ),
        args => ['show-options'],
    ),
    undef,
    '_tmux_stdout returns undef when a succeeding tmux call produced no stdout at all',
);

# --- _dashboard_command_path ------------------------------------------------

{
    local %ENV = %ENV;
    $ENV{DEVELOPER_DASHBOARD_ENTRYPOINT} = '/opt/dd/bin/d2';
    is( Developer::Dashboard::CLI::Ticket::_dashboard_command_path(), '/opt/dd/bin/d2', '_dashboard_command_path prefers an explicit entrypoint override' );
}

{
    local %ENV = %ENV;
    $ENV{DEVELOPER_DASHBOARD_ENTRYPOINT} = '';
    $ENV{PATH}                           = test_path($dash_bin);
    is(
        Developer::Dashboard::CLI::Ticket::_dashboard_command_path(),
        $dash_d2,
        '_dashboard_command_path ignores an empty entrypoint override and searches PATH',
    );
}

{
    local %ENV = %ENV;
    delete $ENV{DEVELOPER_DASHBOARD_ENTRYPOINT};
    $ENV{PATH} = test_path($empty_bin);
    is( Developer::Dashboard::CLI::Ticket::_dashboard_command_path(), 'd2', '_dashboard_command_path falls back to the bare command name when PATH holds no d2' );
}

# --- _run_workspace_docker_compose ------------------------------------------

{
    my $fake_dashboard = File::Spec->catfile( $home, 'fake-dashboard.pl' );
    my $marker = File::Spec->catfile( $home, 'workspace-shell-injection-marker' );
    $fake_dashboard = write_perl_stub_command( $fake_dashboard, <<'FAKE_DASHBOARD' );
#!/usr/bin/env perl
use strict;
use warnings;
print join "\n", @ARGV;
print "\n";
exit( $ENV{DASHBOARD_STUB_EXIT} || 0 );
FAKE_DASHBOARD
    my $argument = "safe; touch $marker";
    local $ENV{DEVELOPER_DASHBOARD_ENTRYPOINT} = $fake_dashboard;
    local $ENV{DASHBOARD_STUB_EXIT} = 0;
    my $result;
    my ( $stdout, $stderr, $exit ) = capture {
        $result = Developer::Dashboard::CLI::Ticket::_run_workspace_docker_compose(
            args => [ 'up', '-d', '--build', $argument ],
        );
        return $result->{exit_code};
    };
    is( $exit, 0, '_run_workspace_docker_compose returns a successful process status' );
    is_deeply(
        [ split /\n/, $stdout ],
        [ qw(docker compose up -d --build), $argument ],
        '_run_workspace_docker_compose sends each argument directly through the d2 entrypoint',
    );
    ok( !-e $marker, '_run_workspace_docker_compose does not interpret an alias argument through a shell' );
    my ( $probe_stdout, $probe_stderr, $probe_exit, $probe_result );
    ( $probe_stdout, $probe_stderr, $probe_exit ) = capture {
        $probe_result = Developer::Dashboard::CLI::Ticket::_run_workspace_docker_compose(
            args => [ 'ps', '--status', 'running', '--services', 'workspace' ],
            capture_stdout => 1,
        );
        return $probe_result->{exit_code};
    };
    is( $probe_stdout, '', '_run_workspace_docker_compose keeps internal status output out of the user stream' );
    is( $probe_result->{stdout}, "docker\ncompose\nps\n--status\nrunning\n--services\nworkspace\n",
        '_run_workspace_docker_compose returns captured status output for exact service matching' );
    is( $probe_exit, 0, '_run_workspace_docker_compose returns the captured probe exit status' );
    $ENV{DASHBOARD_STUB_EXIT} = 7;
    my $failed = Developer::Dashboard::CLI::Ticket::_run_workspace_docker_compose( args => ['compose-failure'] );
    is( $failed->{exit_code}, 7, '_run_workspace_docker_compose returns a nonzero dashboard exit status' );

    local $ENV{DEVELOPER_DASHBOARD_ENTRYPOINT} = File::Spec->catfile( $home, 'not-an-entrypoint' );
    unavailable_entrypoint_ok(
        sub { Developer::Dashboard::CLI::Ticket::_run_workspace_docker_compose( args => [] ) },
        qr/Unable to execute d2 Docker Compose command/,
        '_run_workspace_docker_compose reports an unavailable dashboard executable',
    );
    unavailable_entrypoint_ok(
        sub {
            Developer::Dashboard::CLI::Ticket::_run_workspace_docker_compose(
                args        => [],
                interactive => 1,
            );
        },
        qr/Unable to execute d2 Docker Compose command/,
        '_run_workspace_docker_compose reports an unavailable interactive dashboard executable',
    );

    {
        no warnings 'redefine';
        local *Developer::Dashboard::CLI::Ticket::capture = sub { return ( '', '', undef ) };
        my $undefined_status = error_from( sub {
            Developer::Dashboard::CLI::Ticket::_run_workspace_docker_compose( args => [] );
        } );
        like( $undefined_status, qr/Unable to execute d2 Docker Compose command.*process status was unavailable/s,
            '_run_workspace_docker_compose rejects an undefined captured process status' );
    }

    {
        no warnings 'redefine';
        local *Developer::Dashboard::CLI::Ticket::capture = sub { return ( undef, undef, 0 ) };
        my $empty_output = Developer::Dashboard::CLI::Ticket::_run_workspace_docker_compose( args => [] );
        ok( !defined $empty_output->{stdout} && !defined $empty_output->{stderr},
            '_run_workspace_docker_compose safely returns undefined captured streams on success' );
    }

    {
        my $fake_output = File::Spec->catfile( $home, 'fake-dashboard-output.pl' );
        $fake_output = write_perl_stub_command( $fake_output, "#!/usr/bin/env perl\nprint \"compose output\\n\";\nprint STDERR \"compose diagnostic\\n\";\n" );
        local $ENV{DEVELOPER_DASHBOARD_ENTRYPOINT} = $fake_output;
        my ( $visible_stdout, $visible_stderr, $exit ) = capture {
            Developer::Dashboard::CLI::Ticket::_run_workspace_docker_compose( args => [] );
            return 0;
        };
        is( $exit, 0, '_run_workspace_docker_compose preserves a successful process status with both output streams' );
        is( $visible_stdout, "compose output\n", '_run_workspace_docker_compose prints successful Compose stdout' );
        is( $visible_stderr, "compose diagnostic\n", '_run_workspace_docker_compose prints successful Compose stderr' );
    }

    {
        my $fake_output = File::Spec->catfile( $home, 'fake-dashboard-interactive-output.pl' );
        $fake_output = write_perl_stub_command( $fake_output, "#!/usr/bin/env perl\nprint \"interactive output\\n\";\nprint STDERR \"interactive diagnostic\\n\";\n" );
        local $ENV{DEVELOPER_DASHBOARD_ENTRYPOINT} = $fake_output;
        my ( $visible_stdout, $visible_stderr, $exit, $result );
        ( $visible_stdout, $visible_stderr, $exit ) = capture {
            $result = Developer::Dashboard::CLI::Ticket::_run_workspace_docker_compose(
                args        => ['exec-workspace'],
                interactive => 1,
            );
            return $result->{exit_code};
        };
        is( $exit, 0, '_run_workspace_docker_compose preserves a successful interactive Compose exit status' );
        is( $visible_stdout, "interactive output\n", '_run_workspace_docker_compose leaves interactive stdout on the inherited stream' );
        is( $visible_stderr, "interactive diagnostic\n", '_run_workspace_docker_compose leaves interactive stderr on the inherited stream' );
        is( $result->{stdout}, '', '_run_workspace_docker_compose does not return captured stdout for an interactive command' );
        is( $result->{stderr}, '', '_run_workspace_docker_compose does not return captured stderr for an interactive command' );
    }

    local $ENV{DEVELOPER_DASHBOARD_ENTRYPOINT} = $fake_dashboard;
    my $empty_args = Developer::Dashboard::CLI::Ticket::_run_workspace_docker_compose( args => undef );
    is( $empty_args->{exit_code}, 7, '_run_workspace_docker_compose defaults a missing argument list to an empty list' );

    my $invalid_args_error = error_from( sub {
        Developer::Dashboard::CLI::Ticket::_run_workspace_docker_compose( args => 'not-an-array' );
    } );
    like( $invalid_args_error, qr/Docker Compose args must be an array reference/,
        '_run_workspace_docker_compose rejects a non-array argument list' );

    my $fake_signal = File::Spec->catfile( $home, 'fake-dashboard-signal.pl' );
    $fake_signal = write_perl_stub_command( $fake_signal, "#!/usr/bin/env perl\nkill 9, \$\$;\nexit 0;\n" );
    local $ENV{DEVELOPER_DASHBOARD_ENTRYPOINT} = $fake_signal;
    my $signaled = Developer::Dashboard::CLI::Ticket::_run_workspace_docker_compose( args => [] );
    # Windows has no signals: a child that kills itself with 9 ends with exit
    # status 9 and no signal bits, so the 128 + signal conversion cannot
    # apply there and the plain exit code comes back.
    is( $signaled->{exit_code}, ( $^O eq 'MSWin32' ? 9 : 137 ), '_run_workspace_docker_compose converts child signal termination to an exit code' );
}

{
    my $d2_bin = File::Spec->catdir( $home, 'd2-entrypoint-bin' );
    make_path($d2_bin);
    my $fake_d2 = File::Spec->catfile( $d2_bin, 'd2' );
    my $fake_d2_body = <<'FAKE_D2';
use strict;
use warnings;
print join "\n", @ARGV;
print "\n";
FAKE_D2
    write_perl_stub_command( $fake_d2, "#!$^X\n$fake_d2_body" );
    local %ENV = %ENV;
    delete $ENV{DEVELOPER_DASHBOARD_ENTRYPOINT};
    $ENV{PATH} = test_path($d2_bin);
    my ( $stdout, $stderr, $exit, $caller_status );
    {
        local $? = 37;
        ( $stdout, $stderr, $exit ) = capture {
            Developer::Dashboard::CLI::Ticket::_run_workspace_docker_compose( args => ['ps'] );
            return $? >> 8;
        };
        $caller_status = $?;
    }
    is( $exit, 0, '_run_workspace_docker_compose launches the installed short entrypoint when no explicit path is set' );
    is( $stdout, "docker\ncompose\nps\n", '_run_workspace_docker_compose invokes d2 with the Docker Compose command prefix' );
    is( $caller_status, 37, '_run_workspace_docker_compose does not leak its child process status into the caller' );

    local $ENV{DEVELOPER_DASHBOARD_ENTRYPOINT} = '';
    my $empty_override = Developer::Dashboard::CLI::Ticket::_run_workspace_docker_compose( args => ['empty-override'] );
    is( $empty_override->{exit_code}, 0, '_run_workspace_docker_compose treats an empty explicit entrypoint as unset' );

    my $dashboard_bin = File::Spec->catdir( $home, 'dashboard-entrypoint-bin' );
    make_path($dashboard_bin);
    my $fake_dashboard = File::Spec->catfile( $dashboard_bin, 'd2' );
    write_stub_command($fake_dashboard);
    local $ENV{PATH} = test_path($dashboard_bin);
    my $dashboard_fallback = Developer::Dashboard::CLI::Ticket::_run_workspace_docker_compose( args => ['dashboard-fallback'] );
    is( $dashboard_fallback->{exit_code}, 0, '_run_workspace_docker_compose uses the d2 entrypoint found on PATH' );

    local $ENV{PATH} = test_path( File::Spec->catdir( $home, 'no-commands-on-this-path' ) );
    unavailable_entrypoint_ok(
        sub { Developer::Dashboard::CLI::Ticket::_run_workspace_docker_compose( args => ['bare-fallback'] ) },
        qr/Unable to execute d2 Docker Compose command 'd2'/,
        '_run_workspace_docker_compose reports when d2 is not executable from PATH',
    );
}

{
    my $missing_alias_error = error_from( sub {
        Developer::Dashboard::CLI::Ticket::_run_docker_workspace( target => $home, docker_compose => sub { return 0 } );
    } );
    like( $missing_alias_error, qr/Missing workspace alias/, '_run_docker_workspace requires a workspace alias' );

    my $missing_target_error = error_from( sub {
        Developer::Dashboard::CLI::Ticket::_run_docker_workspace( workspace => 'foobar', docker_compose => sub { return 0 } );
    } );
    like( $missing_target_error, qr/Missing workspace target directory/, '_run_docker_workspace requires a target directory' );

    my @scalar_calls;
    my $scalar_results = Developer::Dashboard::CLI::Ticket::_run_docker_workspace(
        workspace => 'foobar',
        target    => $home,
        docker_compose => sub {
            my %call = @_;
            push @scalar_calls, [@_];
            return { exit_code => 0, stdout => $call{stage} eq 'check_running' ? "workspace\n" : '' };
        },
    );
    is( scalar @scalar_calls, 3, '_run_docker_workspace accepts successful runner results for a running service' );
    is( $scalar_results->{docker}, 1, '_run_docker_workspace returns success after scalar zero results for all steps' );
    is( $scalar_results->{reused}, 1, '_run_docker_workspace reports reuse for an already-running service' );
    my %running_check = @{ $scalar_calls[0] };
    my %running_alias = @{ $scalar_calls[1] };
    my %running_start = @{ $scalar_calls[2] };
    is( $running_check{stage}, 'check_running', '_run_docker_workspace checks service state before starting or rebuilding it' );
    is_deeply( $running_check{args}, [ 'ps', '--status', 'running', '--services', 'workspace' ],
        '_run_docker_workspace scopes its read-only state check to the workspace service' );
    is( $running_alias{stage}, 'register_alias', '_run_docker_workspace reuses a running service without a build step' );
    is( $running_start{stage}, 'start_workspace', '_run_docker_workspace starts the requested workspace in the reused service' );
    ok( !$running_alias{interactive}, '_run_docker_workspace keeps alias registration non-interactive' );
    is( $running_start{interactive}, 1, '_run_docker_workspace marks the tmux workspace handoff as interactive' );

    my @running_build_calls;
    Developer::Dashboard::CLI::Ticket::_run_docker_workspace(
        workspace   => 'foobar',
        target      => $home,
        force_build => 1,
        docker_compose => sub {
            my %call = @_;
            push @running_build_calls, { %call };
            return { exit_code => 0, stdout => "workspace\n" } if $call{stage} eq 'check_running';
            return { exit_code => 0 };
        },
    );
    ok( ( grep { $_->{stage} eq 'start' } @running_build_calls ) == 0,
        '_run_docker_workspace does not rebuild a workspace that is already running, even with -C' );

    my @scalar_runner_calls;
    my $scalar_runner_result = Developer::Dashboard::CLI::Ticket::_run_docker_workspace(
        workspace => 'foobar',
        target    => $home,
        docker_compose => sub {
            push @scalar_runner_calls, [@_];
            return 0;
        },
    );
    is( $scalar_runner_result->{reused}, 0,
        '_run_docker_workspace treats a successful scalar state result as a stopped service' );
    is( scalar @scalar_runner_calls, 4,
        '_run_docker_workspace accepts scalar exit statuses from each Compose stage' );

    my @stopped_calls;
    my $stopped_result = Developer::Dashboard::CLI::Ticket::_run_docker_workspace(
        workspace => 'foobar',
        target    => $home,
        docker_compose => sub {
            my %call = @_;
            push @stopped_calls, [@_];
            return { exit_code => 0, stdout => '' } if $call{stage} eq 'check_running';
            return 0;
        },
    );
    is( $stopped_result->{reused}, 0, '_run_docker_workspace reports startup for a stopped service' );
    my %stopped_start = @{ $stopped_calls[1] };
    my %stopped_workspace = @{ $stopped_calls[-1] };
    is( $stopped_start{stage}, 'start', '_run_docker_workspace starts a stopped service after checking its state' );
    is_deeply(
        $stopped_start{args},
        [ 'up', '-d', '--no-build', 'workspace' ],
        '_run_docker_workspace explicitly prevents Compose from implicitly building by default',
    );
    ok(
        !grep { $_ eq '--build' } @{ $stopped_start{args} },
        '_run_docker_workspace does not request a build by default',
    );
    ok( !$stopped_start{interactive}, '_run_docker_workspace captures ordinary no-build startup output' );
    is( $stopped_workspace{interactive}, 1, '_run_docker_workspace makes the post-start tmux handoff interactive too' );

    my @build_calls;
    my $build_result = Developer::Dashboard::CLI::Ticket::_run_docker_workspace(
        workspace  => 'foobar',
        target     => $home,
        force_build => 1,
        docker_compose => sub {
            my %call = @_;
            push @build_calls, [@_];
            return { exit_code => 0, stdout => '' } if $call{stage} eq 'check_running';
            return { exit_code => 0 };
        },
    );
    my %build_start = @{ $build_calls[1] };
    is_deeply( $build_start{args}, [ 'up', '-d', '--build', 'workspace' ],
        '_run_docker_workspace adds --build only when explicitly requested' );
    is( $build_start{interactive}, 1, '_run_docker_workspace streams explicitly requested build progress directly' );
    ok( !$build_result->{reused}, '_run_docker_workspace reports a newly built stopped workspace as started' );

    my @start_failure_calls;
    my $start_failure = error_from( sub {
        Developer::Dashboard::CLI::Ticket::_run_docker_workspace(
            workspace => 'foobar',
            target    => $home,
            docker_compose => sub {
                my %call = @_;
                push @start_failure_calls, [@_];
                return { exit_code => 0, stdout => '' } if $call{stage} eq 'check_running';
                return { exit_code => 9, stderr => 'workspace build failed' } if $call{stage} eq 'start';
                return { exit_code => 0 };
            },
        );
    } );
    like( $start_failure, qr/Unable to start Docker workspace service 'workspace'.*workspace build failed/s,
        '_run_docker_workspace reports a stopped-service build failure with Compose diagnostics' );
    is( scalar @start_failure_calls, 2,
        '_run_docker_workspace does not issue in-container commands after a failed service build' );

    my @status_failure_calls;
    my $status_failure = error_from( sub {
        Developer::Dashboard::CLI::Ticket::_run_docker_workspace(
            workspace => 'foobar',
            target    => $home,
            docker_compose => sub {
                push @status_failure_calls, [@_];
                return { exit_code => 9, stderr => 'compose ps failed' };
            },
        );
    } );
    like( $status_failure, qr/Unable to determine whether Docker workspace service 'workspace' is running.*compose ps failed/s,
        '_run_docker_workspace reports service-state errors and refuses to rebuild when state is unknown' );
    is( scalar @status_failure_calls, 1, '_run_docker_workspace runs no mutating command when service state cannot be checked' );

    my $stdout_only_status_error = error_from( sub {
        Developer::Dashboard::CLI::Ticket::_run_docker_workspace(
            workspace => 'foobar',
            target    => $home,
            docker_compose => sub {
                return { exit_code => 9, stdout => 'compose stdout detail', stderr => '' };
            },
        );
    } );
    like( $stdout_only_status_error, qr/compose stdout detail/,
        '_run_docker_workspace includes stdout when a state probe fails without stderr' );

    for my $invalid_result (
        [ [], qr/Docker Compose runner must return an exit code for 'start'/, 'array result' ],
        [ {}, qr/Docker Compose runner must return an exit code for 'start'/, 'missing exit code' ],
    ) {
        my ( $reply, $expected_error, $description ) = @{$invalid_result};
        my $step_result_error = error_from( sub {
            Developer::Dashboard::CLI::Ticket::_run_docker_workspace(
                workspace => 'foobar',
                target    => $home,
                docker_compose => sub {
                    my %call = @_;
                    return { exit_code => 0, stdout => '' } if $call{stage} eq 'check_running';
                    return $reply if $call{stage} eq 'start';
                    return 0;
                },
            );
        } );
        like( $step_result_error, $expected_error,
            "_run_docker_workspace rejects a $description from mutating compose stages" );
    }

    my $array_result_error = error_from( sub {
        Developer::Dashboard::CLI::Ticket::_run_docker_workspace(
            workspace => 'foobar',
            target    => $home,
            docker_compose => sub { return [] },
        );
    } );
    like( $array_result_error, qr/Docker Compose runner must return an exit code for 'check_running'/,
        '_run_docker_workspace rejects a non-hash, non-scalar runner result' );

    my $missing_status_error = error_from( sub {
        Developer::Dashboard::CLI::Ticket::_run_docker_workspace(
            workspace => 'foobar',
            target    => $home,
            docker_compose => sub { return {} },
        );
    } );
    like( $missing_status_error, qr/Docker Compose runner must return an exit code for 'check_running'/,
        '_run_docker_workspace rejects a hash result without an exit code' );
}

{
    my $record = File::Spec->catfile( $home, 'default-docker-workspace-runner.log' );
    my $fake_d2 = File::Spec->catfile( $home, 'fake-default-d2.pl' );
    $fake_d2 = write_perl_stub_command( $fake_d2, <<'FAKE_DEFAULT_D2' );
#!/usr/bin/env perl
use strict;
use warnings;
open my $fh, '>>', $ENV{WORKSPACE_DOCKER_TEST_LOG}
  or die "Unable to open Docker workspace test log: $!";
print {$fh} join("\t", @ARGV), "\n";
close $fh or die "Unable to close Docker workspace test log: $!";
print "workspace\n" if grep { $_ eq 'ps' } @ARGV;
FAKE_DEFAULT_D2
    local $ENV{DEVELOPER_DASHBOARD_ENTRYPOINT} = $fake_d2;
    local $ENV{WORKSPACE_DOCKER_TEST_LOG} = $record;
    my $result = Developer::Dashboard::CLI::Ticket::_run_docker_workspace(
        workspace => 'foobar',
        target    => $home,
    );
    is( $result->{docker}, 1, '_run_docker_workspace uses its built-in Compose runner when none is injected' );
    open my $fh, '<', $record or die "Unable to read Docker workspace test log $record: $!";
    my @commands = <$fh>;
    close $fh or die "Unable to close Docker workspace test log $record: $!";
    is_deeply(
        \@commands,
        [
            "docker\tcompose\tps\t--status\trunning\t--services\tworkspace\n",
            "docker\tcompose\texec\t-e\tDEVELOPER_DASHBOARD_CONFIG_OVERLAY=/dev/shm/developer-dashboard-workspace-config\tworkspace\td2\tpath\tadd\tfoobar\t/workspace\n",
            "docker\tcompose\texec\t-it\t-e\tDEVELOPER_DASHBOARD_CONFIG_OVERLAY=/dev/shm/developer-dashboard-workspace-config\t-e\tTMUX_TMPDIR=/dev/shm\t-e\tLC_CTYPE=C.UTF-8\tworkspace\td2\tworkspace\tfoobar\t-c\n",
        ],
        '_run_docker_workspace reuses a running service without rebuilding and keeps the config overlay private',
    );
}

# --- apply_workspace_environment --------------------------------------------

like( error_from( sub { apply_workspace_environment() } ), qr/Missing session name/, 'apply_workspace_environment requires a session name' );
like(
    error_from( sub { apply_workspace_environment( session => 'DD-1', env => 'nope', tmux => ok_tmux() ) } ),
    qr/Workspace env must be a hash reference/,
    'apply_workspace_environment rejects a non-hash workspace env',
);

{
    local $ENV{PATH} = test_path($fake_bin);
    is( apply_workspace_environment( session => 'DD-1' ), 1, 'apply_workspace_environment defaults to the real tmux runner and an empty env' );
}

{
    my @calls;
    my $tmux = tmux_stub(
        sub {
            my (@argv) = @_;
            push @calls, [@argv];
            return { stdout => "DEVELOPER_DASHBOARD_WORKSPACE_ENV_KEYS=DROPPED:KEPT\n" } if $argv[0] eq 'show-environment';
            return {};
        }
    );

    is(
        apply_workspace_environment(
            session => 'DD-1',
            tmux    => $tmux,
            env     => {
                DEVELOPER_DASHBOARD_WORKSPACE_ENV_KEYS => 'KEPT',
                KEPT                                   => 'value',
            },
        ),
        1,
        'apply_workspace_environment reports success once the session environment is refreshed',
    );

    my @unset = grep { $_->[0] eq 'set-environment' && $_->[3] eq '-u' } @calls;
    is_deeply(
        [ map { $_->[4] } @unset ],
        ['DROPPED'],
        'apply_workspace_environment unsets only the layered keys the workspace no longer carries',
    );
}

{
    my $tmux = tmux_stub(
        sub {
            my (@argv) = @_;
            return { exit_code => 1, stderr => "no server running\n" } if $argv[0] eq 'show-environment';
            return {};
        }
    );
    is(
        apply_workspace_environment( session => 'DD-1', env => { FOO => 'bar' }, tmux => $tmux ),
        1,
        'apply_workspace_environment treats an unreadable session environment as having no previous layered keys',
    );
}

{
    my $tmux = tmux_stub(
        sub {
            my (@argv) = @_;
            return { stdout => "DEVELOPER_DASHBOARD_WORKSPACE_ENV_KEYS=DROPPED\n" } if $argv[0] eq 'show-environment';
            return { exit_code => 1, stderr => "unset refused\n", stdout => "unset detail\n" } if $argv[0] eq 'set-environment' && $argv[3] eq '-u';
            return {};
        }
    );
    my $err = error_from( sub { apply_workspace_environment( session => 'DD-1', env => {}, tmux => $tmux ) } );
    like( $err, qr/Unable to refresh tmux workspace environment for 'DD-1': unset refused/, 'apply_workspace_environment reports tmux stderr when unsetting a dropped key fails' );
    like( $err, qr/unset detail/, 'apply_workspace_environment also reports tmux stdout when unsetting a dropped key fails' );
}

{
    my $tmux = tmux_stub(
        sub {
            my (@argv) = @_;
            return { stdout => "DEVELOPER_DASHBOARD_WORKSPACE_ENV_KEYS=DROPPED\n" } if $argv[0] eq 'show-environment';
            return { exit_code => 1 } if $argv[0] eq 'set-environment' && $argv[3] eq '-u';
            return {};
        }
    );
    my $err = error_from( sub { apply_workspace_environment( session => 'DD-1', env => {}, tmux => $tmux ) } );
    like( $err, qr/Unable to refresh tmux workspace environment for 'DD-1'/, 'apply_workspace_environment still fails loudly when a refused unset says nothing at all' );
}

{
    my $tmux = tmux_stub(
        sub {
            my (@argv) = @_;
            return { exit_code => 1, stderr => "set refused\n", stdout => "set detail\n" } if $argv[0] eq 'set-environment';
            return {};
        }
    );
    my $err = error_from( sub { apply_workspace_environment( session => 'DD-1', env => { FOO => 'bar' }, tmux => $tmux ) } );
    like( $err, qr/Unable to refresh tmux workspace environment for 'DD-1': set refused/, 'apply_workspace_environment reports tmux stderr when seeding a key fails' );
    like( $err, qr/set detail/, 'apply_workspace_environment also reports tmux stdout when seeding a key fails' );
}

{
    my $tmux = tmux_stub(
        sub {
            my (@argv) = @_;
            return { exit_code => 1 } if $argv[0] eq 'set-environment';
            return {};
        }
    );
    my $err = error_from( sub { apply_workspace_environment( session => 'DD-1', env => { FOO => 'bar' }, tmux => $tmux ) } );
    like( $err, qr/Unable to refresh tmux workspace environment for 'DD-1'/, 'apply_workspace_environment still fails loudly when a refused set says nothing at all' );
}

# --- apply_ticket_status / apply_workspace_status ---------------------------

like( error_from( sub { apply_ticket_status() } ), qr/Missing session name/, 'apply_ticket_status requires a session name' );

{
    local $ENV{PATH} = test_path( $fake_bin, $dash_bin );
    is( apply_ticket_status( session => 'DD-1' ), 1, 'apply_ticket_status defaults to the real tmux runner and the resolved d2 entrypoint' );
}

{
    my @calls;
    my $tmux = tmux_stub(
        sub {
            my (@argv) = @_;
            push @calls, [@argv];
            return { stdout => "SAVED-DEFAULT\n" } if $argv[0] eq 'show-options';
            return {};
        }
    );
    is(
        apply_workspace_status( session => 'DD-1', dashboard => '/opt/dd/bin/d2', tmux => $tmux ),
        1,
        'apply_workspace_status configures the session status through the ticket-status implementation',
    );

    my ($restored) = grep { $_->[0] eq 'set-option' && $_->[2] eq 'status-format[1]' } @calls;
    is_deeply(
        $restored,
        [ 'set-option', '-gq', 'status-format[1]', 'SAVED-DEFAULT' ],
        'apply_workspace_status keeps the recorded default status on the second status row',
    );

    my ($indicators) = grep { $_->[0] eq 'set-option' && $_->[2] eq 'status-format[0]' } @calls;
    like( $indicators->[3], qr{\Q/opt/dd/bin/d2\E}, 'apply_workspace_status renders dashboard indicators on the top status row' );
}

{
    my $tmux = tmux_stub(
        sub {
            my (@argv) = @_;
            return { exit_code => 1 } if $argv[0] eq 'show-options';
            return {};
        }
    );
    is(
        apply_ticket_status( session => 'DD-1', dashboard => 'dashboard', tmux => $tmux ),
        1,
        'apply_ticket_status configures a session whose tmux exposes no readable status options',
    );
}

{
    my @calls;
    my $tmux = tmux_stub(
        sub {
            my (@argv) = @_;
            push @calls, [@argv];
            return { stdout => "FMT0\n" } if $argv[0] eq 'show-options' && $argv[2] eq 'status-format[0]';
            return {};
        }
    );
    is(
        apply_ticket_status( session => 'DD-1', dashboard => 'dashboard', tmux => $tmux ),
        1,
        'apply_ticket_status records the live status row as the default before overwriting it',
    );
    my ($saved) = grep { $_->[0] eq 'set-option' && $_->[2] eq '@dd_ticket_status_default' } @calls;
    is_deeply( $saved, [ 'set-option', '-gq', '@dd_ticket_status_default', 'FMT0' ], 'apply_ticket_status saves the discovered status row under the dashboard option' );
}

{
    my $tmux = tmux_stub(
        sub {
            my (@argv) = @_;
            return { stdout => "FMT0\n" } if $argv[0] eq 'show-options' && $argv[2] eq 'status-format[0]';
            return { exit_code => 1, stderr => "save refused\n", stdout => "save detail\n" } if $argv[0] eq 'set-option' && $argv[2] eq '@dd_ticket_status_default';
            return {};
        }
    );
    my $err = error_from( sub { apply_ticket_status( session => 'DD-1', dashboard => 'dashboard', tmux => $tmux ) } );
    like( $err, qr/Unable to record tmux ticket default status for 'DD-1': save refused/, 'apply_ticket_status reports tmux stderr when the default status cannot be recorded' );
    like( $err, qr/save detail/, 'apply_ticket_status also reports tmux stdout when the default status cannot be recorded' );
}

{
    my $tmux = tmux_stub(
        sub {
            my (@argv) = @_;
            return { stdout => "FMT0\n" } if $argv[0] eq 'show-options' && $argv[2] eq 'status-format[0]';
            return { exit_code => 1 } if $argv[0] eq 'set-option' && $argv[2] eq '@dd_ticket_status_default';
            return {};
        }
    );
    my $err = error_from( sub { apply_ticket_status( session => 'DD-1', dashboard => 'dashboard', tmux => $tmux ) } );
    like( $err, qr/Unable to record tmux ticket default status for 'DD-1'/, 'apply_ticket_status still fails loudly when a refused default-status save says nothing at all' );
}

{
    my $tmux = tmux_stub(
        sub {
            my (@argv) = @_;
            return { stdout => "SAVED-DEFAULT\n" } if $argv[0] eq 'show-options';
            return { exit_code => 1, stderr => "status refused\n", stdout => "status detail\n" } if $argv[0] eq 'set-option';
            return {};
        }
    );
    my $err = error_from( sub { apply_ticket_status( session => 'DD-1', dashboard => 'dashboard', tmux => $tmux ) } );
    like( $err, qr/Unable to configure tmux ticket status for 'DD-1': status refused/, 'apply_ticket_status reports tmux stderr when a status option is refused' );
    like( $err, qr/status detail/, 'apply_ticket_status also reports tmux stdout when a status option is refused' );
}

{
    my $tmux = tmux_stub(
        sub {
            my (@argv) = @_;
            return { stdout => "SAVED-DEFAULT\n" } if $argv[0] eq 'show-options';
            return { exit_code => 1 } if $argv[0] eq 'set-option';
            return {};
        }
    );
    my $err = error_from( sub { apply_ticket_status( session => 'DD-1', dashboard => 'dashboard', tmux => $tmux ) } );
    like( $err, qr/Unable to configure tmux ticket status for 'DD-1'/, 'apply_ticket_status still fails loudly when a refused status option says nothing at all' );
}

# --- session_exists ---------------------------------------------------------

like( error_from( sub { session_exists() } ), qr/Missing session name/, 'session_exists requires a session name' );

{
    local $ENV{PATH} = test_path($fake_bin);
    is( session_exists( session => 'DD-1' ), 1, 'session_exists defaults to the real tmux runner' );
}

is( session_exists( session => 'DD-1', tmux => ok_tmux() ), 1, 'session_exists reports an existing session' );
is( session_exists( session => 'DD-1', tmux => tmux_stub( sub { return { exit_code => 1 } } ) ), 0, 'session_exists reports a missing session' );
{
    my @session_query;
    session_exists(
        session => 'demo.docker',
        tmux    => tmux_stub( sub { @session_query = @_; return { exit_code => 0 } } ),
    );
    is_deeply( \@session_query, [ 'has-session', '-t', 'demo_docker' ],
        'session_exists uses tmux-normalized names when a workspace contains dots' );
}

{
    my $err = error_from( sub { session_exists( session => 'DD-1', tmux => tmux_stub( sub { return { exit_code => 2, stderr => "inspect refused\n", stdout => "inspect detail\n" } } ) ) } );
    like( $err, qr/Unable to inspect tmux session 'DD-1': inspect refused/, 'session_exists reports tmux stderr for an unusable tmux' );
    like( $err, qr/inspect detail/, 'session_exists also reports tmux stdout for an unusable tmux' );
}

{
    my $err = error_from( sub { session_exists( session => 'DD-1', tmux => tmux_stub( sub { return { exit_code => 2 } } ) ) } );
    like( $err, qr/Unable to inspect tmux session 'DD-1'/, 'session_exists still fails loudly when an unusable tmux says nothing at all' );
}

# --- list_sessions ----------------------------------------------------------

{
    local $ENV{PATH} = test_path($fake_bin);
    is_deeply( [ list_sessions() ], [], 'list_sessions defaults to the real tmux runner and reports no sessions for empty output' );
}

is_deeply(
    [ list_sessions( tmux => tmux_stub( sub { return { stdout => "alpha\r\n\nbeta\n" } } ) ) ],
    [ 'alpha', 'beta' ],
    'list_sessions splits session names on either line ending and drops blank lines',
);

is( Developer::Dashboard::CLI::Ticket::_tmux_session_name('demo.docker'), 'demo_docker',
    '_tmux_session_name mirrors tmux period-to-underscore normalization' );
is( Developer::Dashboard::CLI::Ticket::_tmux_session_name('DD-123'), 'DD-123',
    '_tmux_session_name leaves ordinary workspace references unchanged' );
like( error_from( sub { Developer::Dashboard::CLI::Ticket::_tmux_session_name() } ), qr/Missing session name/,
    '_tmux_session_name rejects an absent workspace reference' );
like( error_from( sub { Developer::Dashboard::CLI::Ticket::_tmux_session_name('') } ), qr/Missing session name/,
    '_tmux_session_name rejects an empty workspace reference' );
is_deeply( [ list_sessions( tmux => tmux_stub( sub { return { exit_code => 1 } } ) ) ], [], 'list_sessions reports no sessions when tmux has no server running' );

{
    my $err = error_from( sub { list_sessions( tmux => tmux_stub( sub { return { exit_code => 2, stderr => "list refused\n", stdout => "list detail\n" } } ) ) } );
    like( $err, qr/Unable to list tmux ticket sessions: list refused/, 'list_sessions reports tmux stderr for an unusable tmux' );
    like( $err, qr/list detail/, 'list_sessions also reports tmux stdout for an unusable tmux' );
}

{
    my $err = error_from( sub { list_sessions( tmux => tmux_stub( sub { return { exit_code => 2 } } ) ) } );
    like( $err, qr/Unable to list tmux ticket sessions:/, 'list_sessions still fails loudly when an unusable tmux says nothing at all' );
}

# --- build_workspace_plan / build_ticket_plan -------------------------------

{
    local %ENV = %ENV;
    delete $ENV{WORKSPACE_REF};
    delete $ENV{TICKET_REF};

    my $plan = build_workspace_plan( env_workspace => 'DD-1', tmux => ok_tmux() );
    is( $plan->{session}, 'DD-1', 'build_workspace_plan resolves the workspace without an argv list' );
    # The plan carries the native spelling of the cwd (backslashes on Windows).
    is( $plan->{cwd},     File::Spec->canonpath( cwd() ),  'build_workspace_plan defaults the session cwd to the process cwd' );
    is( $plan->{exists},  1,      'build_workspace_plan reports an already-running session' );
    is( $plan->{create},  0,      'build_workspace_plan skips creation for an already-running session' );

    my $empty_cwd_plan = build_workspace_plan( args => ['DD-2'], cwd => '', tmux => ok_tmux() );
    is( $empty_cwd_plan->{cwd}, File::Spec->canonpath( cwd() ), 'build_workspace_plan treats an empty cwd argument as the process cwd' );

    my $create_plan = build_ticket_plan( args => ['DD-3'], cwd => $ws_dir, tmux => tmux_stub( sub { return { exit_code => 1 } } ) );
    is( $create_plan->{cwd},    $ws_dir, 'build_ticket_plan honours an explicit session cwd' );
    is( $create_plan->{create}, 1,       'build_ticket_plan asks for creation when the session does not exist' );
    is( $create_plan->{tmux_session}, 'DD-3', 'build_ticket_plan records the exact tmux session name separately from the workspace reference' );
    is_deeply( $create_plan->{attach_argv}, [ 'attach-session', '-t', 'DD-3' ], 'build_ticket_plan builds the attach argv for the resolved session' );
    is( $create_plan->{create_argv}[0], 'new-session', 'build_ticket_plan builds a detached new-session argv' );
}

# --- run_workspace_command / run_ticket_command -----------------------------

{
    my @calls;
    my $has_session_calls = 0;
    my $tmux = sub {
        my (%args) = @_;
        my @argv = @{ $args{args} || [] };
        push @calls, [@argv];
        if ( $argv[0] eq 'has-session' ) {
            $has_session_calls++;
            return { exit_code => $has_session_calls == 1 ? 1 : 0 };
        }
        if ( $argv[0] eq 'new-session' ) {
            return { exit_code => 1, stderr => "duplicate session: demo.docker\n" };
        }
        return { exit_code => 0 };
    };
    my @attached;
    my $old_cwd = cwd();
    my $plan = run_workspace_command(
        args       => [ 'demo.docker', '-c' ],
        resolve_dir => sub { return $ws_dir },
        tmux       => $tmux,
        attach     => sub { my (%args) = @_; push @attached, $args{args}; return { exit_code => 0 } },
    );
    chdir $old_cwd or die "Unable to restore cwd to $old_cwd: $!";
    is( $plan->{exists}, 1, 'run_workspace_command accepts a duplicate-session response after confirming the session now exists' );
    is( $plan->{create}, 0, 'run_workspace_command updates its plan when another caller created the session first' );
    is( $has_session_calls, 2, 'run_workspace_command rechecks session state only after a failed create' );
    is( scalar( grep { $_->[0] eq 'new-session' } @calls ), 1, 'run_workspace_command makes only one create attempt for a racing session' );
    my ($create_call) = grep { $_->[0] eq 'new-session' } @calls;
    my ($session_flag) = grep { $create_call->[$_] eq '-s' } 0 .. $#{$create_call};
    is( $create_call->[ $session_flag + 1 ], 'demo_docker', 'run_workspace_command creates dotted workspaces under tmux-normalized names' );
    is_deeply( $attached[0], [ 'attach-session', '-t', 'demo_docker' ], 'run_workspace_command attaches using the tmux-normalized session target' );
}

{
    my $has_session_calls = 0;
    my $tmux = sub {
        my (%args) = @_;
        my $operation = $args{args}[0];
        return { exit_code => ++$has_session_calls <= 2 ? 1 : 0 } if $operation eq 'has-session';
        return { exit_code => 1, stderr => "duplicate session: demo.docker\n" } if $operation eq 'new-session';
        return { exit_code => 0 };
    };
    like(
        error_from( sub { run_workspace_command( args => ['demo.docker'], tmux => $tmux, attach => sub { return { exit_code => 0 } } ) } ),
        qr/Unable to create tmux ticket session 'demo\.docker': duplicate session/,
        'run_workspace_command reports the duplicate when a successful session recheck still finds no session',
    );
}

{
    my $has_calls = 0;
    my $tmux = sub {
        my (%args) = @_;
        my @argv = @{ $args{args} || [] };
        if ( $argv[0] eq 'has-session' ) {
            $has_calls++;
            return { exit_code => 1 } if $has_calls == 1;
            return { exit_code => 2, stderr => "server unavailable\n" };
        }
        return { exit_code => 1, stderr => "duplicate session: demo.docker\n" }
          if $argv[0] eq 'new-session';
        return { exit_code => 0 };
    };
    my $err = error_from(
        sub {
            run_workspace_command(
                args        => ['demo.docker'],
                tmux        => $tmux,
                resolve_dir => sub { return undef },
                attach      => sub { return { exit_code => 0 } },
            );
        }
    );
    like( $err, qr/Unable to create tmux ticket session 'demo\.docker': duplicate session/,
        'run_workspace_command preserves a duplicate error when the recheck says the session is still absent' );
}

{
    my $has_calls = 0;
    my $tmux = sub {
        my (%args) = @_;
        my @argv = @{ $args{args} || [] };
        if ( $argv[0] eq 'has-session' ) {
            $has_calls++;
            return { exit_code => 1 } if $has_calls == 1;
            return { exit_code => 2, stderr => "server unavailable\n" };
        }
        return { exit_code => 1, stderr => "duplicate session: demo.docker\n" }
          if $argv[0] eq 'new-session';
        return { exit_code => 2, stderr => "server unavailable\n" };
    };
    my $err = error_from(
        sub {
            run_workspace_command(
                args   => ['demo.docker'],
                tmux   => $tmux,
                attach => sub { return { exit_code => 0 } },
            );
        }
    );
    like( $err, qr/duplicate session: demo\.docker.*Session recheck failed: Unable to inspect tmux session 'demo\.docker': server unavailable/s,
        'run_workspace_command reports both the create race and failed confirmation query' );
}

{
    my @attached;
    my $tmux = sub {
        my (%args) = @_;
        my @argv = @{ $args{args} || [] };
        return { exit_code => 0 }
          if $argv[0] eq 'has-session';
        return { exit_code => 0, stdout => "WORKSPACE_REF=demo_docker\n" }
          if $argv[0] eq 'show-environment' && $argv[-1] eq 'WORKSPACE_REF';
        return { exit_code => 0 };
    };
    my $err = error_from(
        sub {
            run_workspace_command(
                args   => ['demo.docker'],
                tmux   => $tmux,
                attach => sub { my (%args) = @_; push @attached, $args{args}; return { exit_code => 0 } },
            );
        }
    );
    like( $err, qr/Tmux session 'demo_docker' belongs to workspace 'demo_docker', not 'demo\.docker'/,
        'run_workspace_command refuses to attach to an unrelated workspace that collides after tmux dot normalization' );
    is( scalar @attached, 0, 'run_workspace_command does not attach after detecting a normalized-name collision' );
}

{
    like(
        error_from( sub { Developer::Dashboard::CLI::Ticket::_verify_workspace_session_identity( tmux_session => 'demo_docker' ) } ),
        qr/Missing workspace name/,
        '_verify_workspace_session_identity requires a logical workspace name',
    );
    like(
        error_from( sub { Developer::Dashboard::CLI::Ticket::_verify_workspace_session_identity( workspace => 'demo.docker' ) } ),
        qr/Missing session name/,
        '_verify_workspace_session_identity requires a normalized tmux session name',
    );

    {
        no warnings 'redefine';
        local *Developer::Dashboard::CLI::Ticket::tmux_command = sub { return { exit_code => 1 }; };
        is(
            Developer::Dashboard::CLI::Ticket::_verify_workspace_session_identity(
                workspace    => 'demo.docker',
                tmux_session => 'demo_docker',
                tmux         => undef,
            ),
            1,
            '_verify_workspace_session_identity accepts tmux absence as the ordinary missing-session result',
        );
    }

    is(
        Developer::Dashboard::CLI::Ticket::_verify_workspace_session_identity(
            workspace    => 'demo.docker',
            tmux_session => 'demo_docker',
            tmux         => tmux_stub( sub { return { exit_code => 0, stdout => "WORKSPACE_REF=demo.docker\n" } } ),
        ),
        1,
        '_verify_workspace_session_identity accepts the matching logical workspace environment',
    );
    is(
        Developer::Dashboard::CLI::Ticket::_verify_workspace_session_identity(
            workspace    => 'demo.docker',
            tmux_session => 'demo_docker',
            tmux         => tmux_stub( sub { return { exit_code => 0, stdout => "WORKSPACE_REF=\n" } } ),
        ),
        1,
        '_verify_workspace_session_identity accepts a present but empty workspace marker as unowned',
    );
    like(
        error_from(
            sub {
                Developer::Dashboard::CLI::Ticket::_verify_workspace_session_identity(
                    workspace    => 'demo.docker',
                    tmux_session => 'demo_docker',
                    tmux         => tmux_stub( sub { return { exit_code => 2, stderr => "query failed\n" } } ),
                );
            }
        ),
        qr/Unable to verify tmux workspace session 'demo_docker': query failed/,
        '_verify_workspace_session_identity reports a tmux query error',
    );
    like(
        error_from(
            sub {
                Developer::Dashboard::CLI::Ticket::_verify_workspace_session_identity(
                    workspace    => 'demo.docker',
                    tmux_session => 'demo_docker',
                    tmux         => tmux_stub( sub { return { exit_code => 2, stderr => '', stdout => 'query output' } } ),
                );
            }
        ),
        qr/Unable to verify tmux workspace session 'demo_docker': query output/,
        '_verify_workspace_session_identity preserves stdout when tmux stderr is empty',
    );
    like(
        error_from(
            sub {
                Developer::Dashboard::CLI::Ticket::_verify_workspace_session_identity(
                    workspace    => 'demo.docker',
                    tmux_session => 'demo_docker',
                    tmux         => tmux_stub( sub { return { exit_code => 2, stderr => 'query stderr', stdout => '' } } ),
                );
            }
        ),
        qr/Unable to verify tmux workspace session 'demo_docker': query stderr/,
        '_verify_workspace_session_identity preserves stderr when tmux stdout is empty',
    );
    is(
        Developer::Dashboard::CLI::Ticket::_verify_workspace_session_identity(
            workspace    => 'demo.docker',
            tmux_session => 'demo_docker',
            tmux         => tmux_stub( sub { return { exit_code => 1 } } ),
        ),
        1,
        '_verify_workspace_session_identity treats exit status one as a missing session',
    );
}

{
    my $tmux = tmux_stub(
        sub {
            my (@argv) = @_;
            return { exit_code => 1 } if $argv[0] eq 'has-session';
            return {};
        }
    );
    my $plan = run_workspace_command( args => ['DD-1'], tmux => $tmux );
    is( $plan->{session}, 'DD-1', 'run_workspace_command returns the plan it executed' );
    is( $plan->{create},  1,      'run_workspace_command creates a session that does not exist yet' );
}

{
    local %ENV = %ENV;
    delete $ENV{WORKSPACE_REF};
    delete $ENV{TICKET_REF};
    my $plan = run_workspace_command( env_workspace => 'DD-2', tmux => ok_tmux() );
    is( $plan->{session}, 'DD-2', 'run_workspace_command resolves the workspace without an argv list' );
}

{
    # The attach is stubbed here and the tmux runner is not, which is the whole
    # point: this case exercises the REAL tmux_command for the queries and the
    # setup, while refusing the one call that would replace this process. Before
    # DD-537 no stub was needed because the attach was captured like every other
    # call; leaving it unstubbed now ends the test file at this line, silently
    # and with a zero exit, because exec succeeds against the PATH tmux stub. A
    # test that hands its process away does not fail - it stops, and the run
    # looks like a pass with a missing plan.
    local $ENV{PATH} = test_path( $fake_bin, $dash_bin );
    my $plan = run_ticket_command( args => ['DD-3'], attach => sub { return { exit_code => 0 } } );
    is( $plan->{session}, 'DD-3', 'run_ticket_command drives the real tmux runner for every call it captures' );
}

{
    my $err = error_from( sub { run_workspace_command( args => [ '-c', 'DD-4' ], tmux => ok_tmux(), resolve_dir => sub { return undef } ) } );
    like( $err, qr/Workspace 'DD-4' is not a registered d2 path/, 'run_workspace_command refuses -c when the resolver knows nothing about the workspace' );
}

{
    my $err = error_from( sub { run_workspace_command( args => [ '-c', 'DD-5' ], tmux => ok_tmux(), resolve_dir => sub { return '' } ) } );
    like( $err, qr/Workspace 'DD-5' is not a registered d2 path/, 'run_workspace_command refuses -c when the resolver returns an empty path' );
}

{
    my $err = error_from( sub { run_workspace_command( args => [ '-c', 'dd-ticket-unregistered-workspace' ], tmux => ok_tmux() ) } );
    like(
        $err,
        qr/Workspace 'dd-ticket-unregistered-workspace' is not a registered d2 path/,
        'run_workspace_command defaults -c to the registered-paths inventory',
    );
}

{
    my $err = error_from( sub { run_workspace_command( args => [ '-c', 'DD-6' ], tmux => ok_tmux(), resolve_dir => sub { return File::Spec->catfile( $ws_dir, '.env' ) } ) } );
    like( $err, qr/which is not a directory/, 'run_workspace_command refuses -c when the resolved path is not a directory' );
}

{
    my $plan = run_workspace_command( args => [ '-c', 'DD-7' ], tmux => ok_tmux(), resolve_dir => sub { return $ws_dir } );
    is( $plan->{cwd}, $ws_dir, 'run_workspace_command changes into the resolved workspace directory before planning the session' );
    chdir $home or die "Unable to chdir to $home: $!";

    my $alias_plan = run_workspace_command( args => ['DD-7A'], tmux => ok_tmux(), resolve_dir => sub { return $ws_dir } );
    is( $alias_plan->{cwd}, $ws_dir, 'run_workspace_command also changes into a resolved path alias without -c' );
    chdir $home or die "Unable to restore cwd after path alias test: $!";

    my $forced_chdir_failure = sub { $! = EACCES; return 0 };
    my $chdir_error = error_from( sub {
        run_workspace_command(
            args             => [ '-c', 'DD-7F' ],
            resolve_dir      => sub { return $ws_dir },
            change_directory => $forced_chdir_failure,
            tmux             => ok_tmux(),
            attach           => sub { return { exit_code => 0 } },
        );
    } );
    like( $chdir_error, qr/Unable to change directory to .*for workspace 'DD-7F'/,
        'run_workspace_command reports a failed directory change for an explicit -c request' );

    $chdir_error = error_from( sub {
        run_workspace_command(
            args             => ['DD-7G'],
            resolve_dir      => sub { return $ws_dir },
            change_directory => $forced_chdir_failure,
            tmux             => ok_tmux(),
            attach           => sub { return { exit_code => 0 } },
        );
    } );
    like( $chdir_error, qr/Unable to change directory to .*for workspace path alias 'DD-7G'/,
        'run_workspace_command reports a failed directory change for a resolved path alias' );

    my $unresolved_plan = run_workspace_command( args => ['DD-7B'], tmux => ok_tmux(), resolve_dir => sub { return undef } );
    ok( $unresolved_plan->{cwd}, 'run_workspace_command keeps the normal cwd when the workspace is not a path alias' );

    my $blocked_dir = File::Spec->catdir( $home, 'blocked-workspace-directory' );
    make_path($blocked_dir);
    SKIP: {
        chmod 0000, $blocked_dir or skip 'chmod not honored on this filesystem', 2;
        if ( opendir my $probe, $blocked_dir ) {
            closedir $probe or die "Unable to close permission probe for $blocked_dir: $!";
            chmod 0700, $blocked_dir or die "Unable to restore permissions on $blocked_dir: $!";
            skip 'running root can still access a mode-0000 directory', 2;
        }
        my $chdir_error = error_from( sub {
            run_workspace_command( args => ['DD-7C'], tmux => ok_tmux(), resolve_dir => sub { return $blocked_dir } );
        } );
        like( $chdir_error, qr/Unable to change directory to .*blocked-workspace-directory.*for workspace path alias 'DD-7C'/,
            'run_workspace_command reports a real chdir failure for an inaccessible directory' );
        $chdir_error = error_from( sub {
            run_workspace_command( args => [ '-c', 'DD-7D' ], tmux => ok_tmux(), resolve_dir => sub { return $blocked_dir } );
        } );
        like( $chdir_error, qr/Unable to change directory to .*blocked-workspace-directory.*for workspace 'DD-7D'/,
            'run_workspace_command reports a real chdir failure for an inaccessible -c target' );
        chmod 0700, $blocked_dir or die "Unable to restore permissions on $blocked_dir: $!";
    }
    my $file_error = error_from( sub {
        run_workspace_command( args => ['DD-7E'], tmux => ok_tmux(), resolve_dir => sub { return File::Spec->catfile( $ws_dir, '.env' ) } );
    } );
    like( $file_error, qr/Workspace path alias 'DD-7E' resolves to .*which is not a directory/,
        'run_workspace_command refuses a non-directory path alias without -c' );
}

{
    my @docker_calls;
    my @docker_cwds;
    my $docker_result = run_workspace_command(
        args => [ '-c', 'foobar', '--docker' ],
        resolve_dir => sub { return $ws_dir },
        tmux => ok_tmux(),
        attach => sub { return { exit_code => 0 } },
        docker_compose => sub {
            my (%call) = @_;
            push @docker_calls, { %call };
            push @docker_cwds, abs_path( cwd() );
            return { exit_code => 0, stdout => '' } if $call{stage} eq 'check_running';
            return { exit_code => 0 };
        },
    );
    is( $docker_result->{docker}, 1, 'workspace --docker selects the container workspace flow' );
    is( $docker_result->{workspace}, 'foobar', 'container workspace flow preserves the alias as its workspace name' );
    is( $docker_result->{cwd}, $ws_dir, 'container workspace flow changes into the resolved alias path first' );
    is_deeply(
        [ map { $_->{args} } @docker_calls ],
        [
            [ 'ps', '--status', 'running', '--services', 'workspace' ],
            [ 'up', '-d', '--no-build', 'workspace' ],
            [ 'exec', '-e', 'DEVELOPER_DASHBOARD_CONFIG_OVERLAY=/dev/shm/developer-dashboard-workspace-config', 'workspace', 'd2', 'path', 'add', 'foobar', '/workspace' ],
            [ 'exec', '-it', '-e', 'DEVELOPER_DASHBOARD_CONFIG_OVERLAY=/dev/shm/developer-dashboard-workspace-config', '-e', 'TMUX_TMPDIR=/dev/shm', '-e', 'LC_CTYPE=C.UTF-8', 'workspace', 'd2', 'workspace', 'foobar', '-c' ],
        ],
        'container workspace flow explicitly disables implicit builds, keeps the host alias private, and passes a writable tmux socket directory',
    );
    is_deeply(
        [ map { $_->{stage} } @docker_calls ],
        [qw(check_running start register_alias start_workspace)],
        'container workspace steps are explicitly identified for diagnostics and testing',
    );
    is_deeply( \@docker_cwds, [ map { abs_path($ws_dir) } 1 .. 4 ],
        'every Compose stage runs with the resolved alias directory as the current project root' );

    my @docker_build_calls;
    run_workspace_command(
        args => [ 'foobar', '-d', '-C' ],
        resolve_dir => sub { return $ws_dir },
        docker_compose => sub {
            my %call = @_;
            push @docker_build_calls, { %call };
            return { exit_code => 0, stdout => '' } if $call{stage} eq 'check_running';
            return { exit_code => 0 };
        },
    );
    is_deeply( $docker_build_calls[1]->{args}, [ 'up', '-d', '--build', 'workspace' ],
        'workspace -d -C opts into a Compose build for a stopped service' );
    is( $docker_build_calls[1]->{interactive}, 1,
        'workspace -d -C streams build progress instead of capturing it until build completion' );
    chdir $home or die "Unable to restore cwd after container workspace test: $!";
}

{
    my @docker_calls;
    my $absolute_target = File::Spec->rel2abs($ws_dir);
    my $err = error_from( sub {
        run_workspace_command(
            args => [ '-c', $absolute_target, '--docker' ],
            resolve_dir => sub { return $absolute_target },
            docker_compose => sub { push @docker_calls, {@_}; return { exit_code => 0 } },
        );
    } );
    like( $err, qr/Docker workspaces require a registered directory alias, not an absolute path/,
        'container workspace flow rejects a raw path instead of treating it as a registered alias' );
    is( scalar @docker_calls, 0, 'raw path rejection occurs before Compose is called' );
}

{
    my @docker_calls;
    my $err = error_from( sub {
        run_workspace_command(
            args => [ 'foobar', '-d' ],
            resolve_dir => sub { return $ws_dir },
            tmux => ok_tmux(),
            attach => sub { return { exit_code => 0 } },
            docker_compose => sub { push @docker_calls, {@_}; return { exit_code => 0 } },
        );
    } );
    like( $err, qr/--docker requires -c or -C and a registered directory alias/,
        'workspace --docker requires an explicit -c or -C alias request' );
    is( scalar @docker_calls, 0, 'invalid workspace --docker invocation runs no Compose commands' );

    my $build_without_docker = error_from( sub {
        run_workspace_command(
            args => [ 'foobar', '-C' ],
            resolve_dir => sub { return $ws_dir },
            docker_compose => sub { push @docker_calls, {@_}; return { exit_code => 0 } },
        );
    } );
    like( $build_without_docker, qr/-C requires -d\/--docker/,
        'uppercase -C fails clearly unless Docker mode is also selected' );
    is( scalar @docker_calls, 0, 'invalid -C without Docker mode runs no Compose commands' );
}

{
    my @docker_calls;
    my $err = error_from( sub {
        run_workspace_command(
            args => [ '-c', 'foobar', '--docker' ],
            resolve_dir => sub { return $ws_dir },
            tmux => ok_tmux(),
            attach => sub { return { exit_code => 0 } },
            docker_compose => sub {
                my (%call) = @_;
                push @docker_calls, { %call };
                return { exit_code => 1, stderr => "no such service: workspace\n" };
            },
        );
    } );
    like( $err, qr/workspace service.*configure.*workspace.*service/is,
        'missing workspace service failure tells the user to configure the Compose service' );
    is( scalar @docker_calls, 1, 'failed Compose startup does not register an alias or start an inner workspace' );
}

{
    my @docker_calls;
    my $err = error_from( sub {
        run_workspace_command(
            args => [ '-c', 'foobar', '--docker' ],
            resolve_dir => sub { return $ws_dir },
            tmux => ok_tmux(),
            attach => sub { return { exit_code => 0 } },
            docker_compose => sub {
                my (%call) = @_;
                push @docker_calls, { %call };
                return { exit_code => 0, stdout => "workspace\n" } if $call{stage} eq 'check_running';
                return { exit_code => @docker_calls == 2 ? 1 : 0, stderr => "alias registration failed\n" };
            },
        );
    } );
    like( $err, qr/Unable to register workspace alias 'foobar' inside Docker service 'workspace'/,
        'alias registration failure remains explicit' );
    is( scalar @docker_calls, 2, 'alias registration failure prevents inner workspace startup' );
}

{
    my @docker_calls;
    my $err = error_from( sub {
        run_workspace_command(
            args => [ '-c', 'foobar', '-d' ],
            resolve_dir => sub { return $ws_dir },
            docker_compose => sub {
                my (%call) = @_;
                push @docker_calls, { %call };
                return { exit_code => 0, stdout => "workspace\n" } if $call{stage} eq 'check_running';
                return { exit_code => @docker_calls == 3 ? 1 : 0, stdout => "inner failed\n" };
            },
        );
    } );
    like( $err, qr/Unable to start workspace 'foobar' inside Docker service 'workspace'/,
        'inner workspace startup failure is reported with the workspace and service names' );
    is( scalar @docker_calls, 3, 'inner workspace failure happens only after successful setup and alias registration' );
}

{
    my $tmux = tmux_stub(
        sub {
            my (@argv) = @_;
            return { exit_code => 1 } if $argv[0] eq 'has-session';
            return { exit_code => 1, stderr => "create refused\n", stdout => "create detail\n" } if $argv[0] eq 'new-session';
            return {};
        }
    );
    my $err = error_from( sub { run_workspace_command( args => ['DD-8'], tmux => $tmux ) } );
    like( $err, qr/Unable to create tmux ticket session 'DD-8': create refused/, 'run_workspace_command reports tmux stderr when session creation fails' );
    like( $err, qr/create detail/, 'run_workspace_command also reports tmux stdout when session creation fails' );
}

{
    my $tmux = tmux_stub(
        sub {
            my (@argv) = @_;
            return { exit_code => 1 } if $argv[0] eq 'has-session';
            return { exit_code => 1 } if $argv[0] eq 'new-session';
            return {};
        }
    );
    my $err = error_from( sub { run_workspace_command( args => ['DD-9'], tmux => $tmux ) } );
    like( $err, qr/Unable to create tmux ticket session 'DD-9'/, 'run_workspace_command still fails loudly when a refused creation says nothing at all' );
}

{
    my $tmux = tmux_stub(
        sub {
            my (@argv) = @_;
            return { exit_code => 1, stderr => "attach refused\n", stdout => "attach detail\n" } if $argv[0] eq 'attach-session';
            return {};
        }
    );
    my $err = error_from( sub { run_ticket_command( args => ['DD-10'], tmux => $tmux ) } );
    like( $err, qr/Unable to attach tmux ticket session 'DD-10': attach refused/, 'run_ticket_command reports tmux stderr when attaching fails' );
    like( $err, qr/attach detail/, 'run_ticket_command also reports tmux stdout when attaching fails' );
}

{
    my $tmux = tmux_stub(
        sub {
            my (@argv) = @_;
            return { exit_code => 1 } if $argv[0] eq 'attach-session';
            return {};
        }
    );
    my $err = error_from( sub { run_ticket_command( args => ['DD-11'], tmux => $tmux ) } );
    like( $err, qr/Unable to attach tmux ticket session 'DD-11'/, 'run_ticket_command still fails loudly when a refused attach says nothing at all' );
}

# DD-537: attaching is a handoff, not a captured command.
#
# Every other tmux call this module makes is a query whose output is read. The
# attach is the last thing the command does, it is interactive, and it lasts as
# long as the session. Running it through the capturing runner funnelled a
# full-screen terminal application through Capture::Tiny and left the perl
# process parked underneath it for the life of the session doing nothing but
# waiting for an exit code. It execs now, so tmux inherits the terminal and the
# perl process is gone rather than idle.
#
# The RESOLUTION is a named sub precisely so it can be tested. The exec itself
# cannot be: it replaces the process image, so Devel::Cover never gets to write
# what it observed, and a forked child that execs successfully takes its
# coverage with it. That one line is annotated uncoverable, exactly as the same
# handoff is in SkillDispatcher and PageRuntime.
{
    my $explicit = sub { return { exit_code => 0 } };
    my $runner   = sub { return { exit_code => 0 } };

    is( resolve_attach_runner( attach => $explicit, tmux => $runner ),
        $explicit, 'an explicit attach runner wins, so a test can observe the handoff' );

    is( resolve_attach_runner( tmux => $runner ),
        $runner, 'an injected tmux runner also takes the attach - injecting a runner means nothing real should happen' );

    is( resolve_attach_runner(),
        \&Developer::Dashboard::CLI::Ticket::exec_workspace_attach,
        'with nothing injected the attach execs, replacing this process instead of parenting it' );
}

{
    my @attached;
    my $tmux = tmux_stub( sub { return {} } );
    run_workspace_command(
        args   => ['DD-12'],
        tmux   => $tmux,
        attach => sub { my (%args) = @_; push @attached, $args{args}; return { exit_code => 0 } },
    );
    is_deeply( \@attached, [ [ 'attach-session', '-t', 'DD-12' ] ],
        'run_workspace_command hands the attach argv to the attach runner, not to the capturing runner' );
}

{
    my $tmux = tmux_stub( sub { return {} } );
    my $err  = error_from(
        sub {
            run_workspace_command(
                args   => ['DD-13'],
                tmux   => $tmux,
                attach => sub { return { exit_code => 1, stderr => "refused\n" } },
            );
        }
    );
    like( $err, qr/Unable to attach tmux ticket session 'DD-13': refused/,
        'a refused attach still fails loudly when it comes back through an attach runner' );
}


# exec_workspace_attach's GUARD is reachable even though its handoff is not: it
# rejects a bad argv before reaching exec. Covering it matters because the sub
# was otherwise entirely unexercised, which read as a subroutine nobody calls
# rather than as a handoff nobody can record.
{
    like(
        error_from( sub { Developer::Dashboard::CLI::Ticket::exec_workspace_attach( args => 'not-an-array' ) } ),
        qr/tmux args must be an array reference/,
        'the exec handoff refuses a non-array argv before it hands the process away',
    );
}

{
    my $received_tmpdir;
    no warnings 'redefine';
    local *Developer::Dashboard::CLI::Ticket::_tmux_socket_directory = sub { return '/dev/shm' };
    local *Developer::Dashboard::CLI::Ticket::_exec_tmux = sub {
        $received_tmpdir = $ENV{TMUX_TMPDIR};
        return 0;
    };
    my $err = error_from( sub {
        Developer::Dashboard::CLI::Ticket::exec_workspace_attach( args => ['attach-session'] );
    } );
    is( $received_tmpdir, '/dev/shm', 'exec_workspace_attach passes the writable socket directory into the interactive tmux client' );
    like( $err, qr/Unable to exec tmux to attach the workspace session/, 'exec_workspace_attach still reports a failed process handoff' );
}


{
    # An attach runner that returns nothing at all: the || {} guard exists so a
    # runner which reports nothing is treated as success rather than crashing on
    # an undefined hash.
    my $tmux = tmux_stub( sub { return {} } );
    my $plan = run_workspace_command( args => ['DD-14'], tmux => $tmux, attach => sub { return } );
    is( $plan->{session}, 'DD-14', 'an attach runner that returns nothing is treated as a silent success' );
}

{
    like(
        error_from( sub { Developer::Dashboard::CLI::Ticket::exec_workspace_attach() } ),
        qr/tmux args must be an array reference/,
        'the exec handoff refuses to attach with no arguments at all, rather than execing a bare tmux',
    );
}


{
    my $stdout_path = File::Spec->catfile( $home, 'failed-tmux-exec.stdout' );
    my $stderr_path = File::Spec->catfile( $home, 'failed-tmux-exec.stderr' );
    my @include = map { '-I' . File::Spec->catdir( $repo, $_ ) } qw(lib blib/lib blib/arch);
    my @coverage_switch = devel_cover_switches($ENV{HARNESS_PERL_SWITCHES});
    my $pid = spawn(
        [
            $^X, @include, @coverage_switch, '-e',
            q{use Developer::Dashboard::CLI::Ticket (); local $SIG{__WARN__} = 'DEFAULT'; Developer::Dashboard::CLI::Ticket::_exec_tmux('attach-session'); exit 23;},
        ],
        {
            cwd    => $repo,
            env    => { PATH => '/directory-that-does-not-exist' },
            stdout => $stdout_path,
            stderr => $stderr_path,
        },
    );
    die "Unable to spawn failed tmux exec test: $!\n" if !defined $pid;
    my $status = wait_process($pid);
    open my $stderr_fh, '<', $stderr_path or die "Unable to read $stderr_path: $!";
    local $/;
    my $stderr = <$stderr_fh>;
    close $stderr_fh or die "Unable to close $stderr_path: $!";
    is( $status, 23, 'the direct tmux exec helper returns control when tmux cannot be found' );
    like( $stderr, qr/Can't exec "tmux"/, 'a failed direct exec reports the operating-system error' );
}


{
    # The exec handoff is driven through a deterministic failed-exec result.
    # Devel::Cover cannot attribute a statement immediately after Perl's exec
    # operator, so replace that OS boundary here and exercise the caller's error.
    # The direct helper's own command invocation is covered by the earlier tmux
    # runner tests; only a successful exec stays unreachable by design.
    local $ENV{PATH} = test_path($empty_bin);
    no warnings 'redefine';
    local $! = ENOENT;
    local *Developer::Dashboard::CLI::Ticket::_exec_tmux = sub { return; };

    like(
        error_from( sub { Developer::Dashboard::CLI::Ticket::exec_workspace_attach( args => ['attach-session'] ) } ),
        qr/Unable to exec tmux to attach the workspace session/,
        'when the handoff cannot exec at all it says so, rather than failing silently',
    );
}

is_deeply( \@warnings, [], 'no warnings were emitted during the CLI ticket coverage run' )
  or diag( "warnings:\n" . join( '', @warnings ) );

done_testing;

__END__

=pod

=head1 NAME

t/91-cli-ticket-coverage.t - branch and condition coverage closure for the tmux workspace/ticket CLI helper

=head1 PURPOSE

This test is the executable coverage contract for
C<Developer::Dashboard::CLI::Ticket>. It drives every decision point in the
tmux workspace runtime: the C<-c> argv split, the workspace-name resolution
ladder from argv through explicit arguments to the ambient reference
variables, the layered C<.env> chain walk that seeds a session, the dashboard
entrypoint lookup, the session create-versus-attach plan, and every tmux
failure report. Read it to see the concrete inputs that reach each branch and
condition instead of inferring them from the module source.

=head1 WHY IT EXISTS

It exists because this helper is mostly decisions, and almost all of them are
about things going wrong: tmux exiting non-zero, a session environment that
cannot be read back, a workspace name that no layer registers, a status option
the server refuses. Those paths never run in a healthy session, so they rot
silently unless a test pins them. This file supplies a stubbed tmux runner and
a stubbed PATH so each refusal, each fallback, and each empty-string edge is
exercised deliberately, keeping the module at full branch and condition
coverage.

=head1 WHEN TO USE

Use this file when changing how the helper picks a workspace name, what tmux
environment variables a session is seeded with, how concurrent duplicate
session creation is handled, how the top status row is
composed, how C<-c>/C<-C> resolve a registered directory and Docker build
behavior, or how tmux failures are
reported back to the user. It also pins path-alias chdir failures for both the
ordinary and C<-c> forms - and whenever the coverage gate reports an
uncovered branch or condition in the ticket helper. Skill aliases are checked
at root, nested, and deeper skill levels; a public CLI subprocess with a fake
tmux verifies the actual C<workspace -c> handoff.
Docker mode is tested with an injected Compose runner that records cwd, exact
argument arrays, and stage ordering. It proves startup failure prevents both
in-container calls, alias-registration failure prevents workspace startup,
and inner-workspace errors remain visible. It also verifies a running service is
reused without rebuilding, a stopped service starts without a build by default,
and uppercase C<-C> requests a cached build whose progress is streamed live.
A private in-container config overlay keeps the host alias unchanged.
C<TMUX_TMPDIR=/dev/shm> and C<LC_CTYPE=C.UTF-8> into the container so an older
installed workspace CLI uses a writable socket location and tmux retains UTF-8
prompt/status icons without overriding the broader language locale. The test
also guards that ordinary workspace environment construction does not force
that Docker-only locale. The direct runner leaves output streams uncaptured.
Tmux socket selection honors
C<TMUX_TMPDIR>, falls back to
C</dev/shm> when C</tmp> is unwritable, and reports when neither is usable. A
fake C<d2> executable verifies the default Compose
handoff uses an argument list without shell interpretation; a missing-C<tmux>
child, launched and reaped through GoRoutine, exercises the
failed C<exec> boundary without replacing the test process. When the coverage
harness is active, that child receives the complete C<Devel::Cover> switch so
the direct C<exec> helper's control-return path is recorded in the same
database. Entrypoint fallback, signal status,
invalid arguments, and malformed runner results are also covered explicitly.

=head1 HOW TO USE

Run C<d2 docker compose exec dev prove -lv t/91-cli-ticket-coverage.t> while
iterating, then keep it green under the full Docker test and Devel::Cover runs
before release. The test is
hermetic: it roots HOME at a temporary directory and moves the process into
it. A public-entrypoint subprocess invokes C<bin/d2> with a fake C<tmux>, so
C<workspace -c> is verified through the short command without contacting a
real tmux server. A race fixture makes the initial existence query miss a
session, returns tmux's duplicate-session error on creation, and confirms the
second query controls whether attachment proceeds; an unconfirmed duplicate
and a failed confirmation query remain visible errors.

=head1 WHAT USES IT

Developers during TDD, the full C<prove -lr t> suite, and the coverage gates
all rely on this file to keep the ticket helper's decision points exercised and
its failure modes explicit.

=head1 EXAMPLES

Example 1:

  prove -lv t/91-cli-ticket-coverage.t

Run the focused ticket-helper coverage test by itself.

Example 2:

  HARNESS_PERL_SWITCHES=-MDevel::Cover prove -lv t/91-cli-ticket-coverage.t

Exercise the same test while collecting coverage for the ticket helper.

Example 3:

  prove -lr t

Run it inside the whole repository suite before calling the work finished.

=cut
