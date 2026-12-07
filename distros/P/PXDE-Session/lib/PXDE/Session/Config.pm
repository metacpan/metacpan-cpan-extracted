package PXDE::Session::Config;
use v5.36;
use Carp qw(croak);
use JSON::PP ();
use File::Spec ();

our $VERSION = '0.001';

sub default_path ($class) {
    my $base = $ENV{XDG_CONFIG_HOME};
    if (!defined($base) || !File::Spec->file_name_is_absolute($base)) {
        my $home = $ENV{HOME};
        croak 'HOME must be an absolute path' unless defined($home)
            && File::Spec->file_name_is_absolute($home);
        $base = File::Spec->catdir($home, '.config');
    }
    return File::Spec->catfile($base, 'pxde', 'session.json');
}

sub new ($class, %option) {
    my %config = (
        window_manager => ['xfwm4'],
        shutdown_timeout => 5,
        startup_timeout => 10,
        x11 => 0,
        service_command => undef,
        components => [],
        autostart => 0,
        autostart_terminal => ['xterm', '-e'],
        %option,
    );
    croak 'Unknown setting: ' . join(', ', sort grep {
        $_ ne 'window_manager' && $_ ne 'shutdown_timeout' && $_ ne 'startup_timeout' && $_ ne 'x11' && $_ ne 'service_command' && $_ ne 'components' && $_ ne 'autostart' && $_ ne 'autostart_terminal'
    } keys %config) if keys(%config) != 8;
    my $cmd = _command($config{window_manager}, 'window_manager');
    my $service = defined($config{service_command})
        ? _command($config{service_command}, 'service_command') : undef;
    my $list = $config{components};
    croak 'components must be an array with at most 32 entries'
        unless ref($list) eq 'ARRAY' && @$list <= 32;
    my (@components, %seen);
    for my $entry (@$list) {
        croak 'Each component needs a name and command'
            unless ref($entry) eq 'HASH'
                && !grep({ $_ ne 'name' && $_ ne 'command' && $_ ne 'restart_limit' && $_ ne 'restart_delay' } keys %$entry)
                && exists($entry->{name}) && exists($entry->{command});
        my $name = $entry->{name};
        croak 'Invalid or reserved component name'
            unless defined($name) && !ref($name)
                && $name =~ /\A[a-zA-Z][a-zA-Z0-9_-]{0,63}\z/
                && $name ne 'window_manager' && $name ne 'service';
        croak "Duplicate component name: $name" if $seen{$name}++;
        my %recovery;
        if (exists $entry->{restart_limit}) {
            my $limit = $entry->{restart_limit};
            croak "restart_limit for $name must be an integer from 0 to 10"
                unless defined($limit) && !ref($limit) && $limit =~ /\A(?:[0-9]|10)\z/;
            $recovery{restart_limit} = 0 + $limit;
        }
        if (exists $entry->{restart_delay}) {
            my $delay = $entry->{restart_delay};
            croak "restart_delay for $name must be from 0.1 to 60 seconds"
                unless defined($delay) && !ref($delay) && $delay =~ /\A\d+(?:\.\d+)?\z/
                    && $delay >= 0.1 && $delay <= 60;
            $recovery{restart_delay} = 0 + $delay;
        }
        push @components, { name => "$name", command => _command($entry->{command}, $name), %recovery };
    }
    my @cmd = @$cmd;
    my $timeout = $config{shutdown_timeout};
    croak 'shutdown_timeout must be a number from 0.01 to 60 seconds'
        unless defined($timeout) && !ref($timeout)
            && $timeout =~ /\A\d+(?:\.\d+)?\z/
            && $timeout >= 0.01 && $timeout <= 60;
    my $startup = $config{startup_timeout};
    croak 'startup_timeout must be a number from 0.01 to 60 seconds'
        unless defined($startup) && !ref($startup)
            && $startup =~ /\A\d+(?:\.\d+)?\z/
            && $startup >= 0.01 && $startup <= 60;
    my $x11 = $config{x11};
    $x11 = $x11 ? 1 : 0 if JSON::PP::is_bool($x11);
    croak 'x11 must be true, false, 1 or 0'
        unless defined($x11) && !ref($x11) && $x11 =~ /\A[01]\z/;
    my $autostart = $config{autostart};
    $autostart = $autostart ? 1 : 0 if JSON::PP::is_bool($autostart);
    croak 'autostart must be true, false, 1 or 0'
        unless defined($autostart) && !ref($autostart) && $autostart =~ /\A[01]\z/;
    my $terminal = _command($config{autostart_terminal}, 'autostart_terminal');
    return bless { window_manager => \@cmd, shutdown_timeout => 0 + $timeout,
        startup_timeout => 0 + $startup, x11 => 0 + $x11,
        service_command => $service, components => \@components, autostart => 0 + $autostart,
        autostart_terminal => $terminal }, $class;
}

sub _command ($cmd, $name) {
    croak "$name must be a nonempty array of command arguments"
        unless ref($cmd) eq 'ARRAY' && @$cmd;
    my @copy;
    for my $arg (@$cmd) {
        croak 'Command arguments must be defined strings without NUL'
            if !defined($arg) || ref($arg) || $arg =~ /\0/;
        my $bytes = "$arg";
        utf8::downgrade($bytes, 1) or croak 'Command arguments must be byte strings';
        push @copy, $bytes;
    }
    croak "$name executable cannot be empty" if $copy[0] eq '';
    return \@copy;
}

sub desktop_defaults ($class) {
    return (
        x11 => 1, window_manager => ['xfwm4'],
        service_command => ['pxde-service'],
        components => [{ name => 'panel', command => ['pxde-panel', '--service'],
            restart_limit => 3, restart_delay => 1 }],
        autostart => 1, startup_timeout => 20,
    );
}

sub load ($class, $path, %defaults) {
    open my $fh, '<:raw', $path or croak "Cannot open $path: $!";
    my $bytes = '';
    while (1) {
        my $n = read($fh, my $chunk, 8192);
        croak "Cannot read $path: $!" unless defined $n;
        last unless $n;
        $bytes .= $chunk;
        croak "Configuration exceeds 64 KiB: $path" if length($bytes) > 65_536;
    }
    close $fh or croak "Cannot close $path: $!";
    my $data = eval { JSON::PP->new->utf8->decode($bytes) };
    croak "Invalid JSON in $path: $@" if $@;
    croak "Configuration in $path must be a JSON object" unless ref($data) eq 'HASH';
    return $class->new(%defaults, %$data);
}

sub window_manager ($self) { return [@{$self->{window_manager}}] }
sub shutdown_timeout ($self) { return $self->{shutdown_timeout} }
sub startup_timeout ($self) { return $self->{startup_timeout} }
sub x11 ($self) { return $self->{x11} }
sub service_command ($self) {
    return $self->{service_command} ? [@{$self->{service_command}}] : undef;
}
sub components ($self) {
    return [map { { %$_, command => [@{$_->{command}}] } } @{$self->{components}}];
}
sub autostart ($self) { $self->{autostart} }
sub autostart_terminal ($self) { [@{$self->{autostart_terminal}}] }
sub as_hash ($self) {
    return { window_manager => $self->window_manager,
             shutdown_timeout => $self->shutdown_timeout, startup_timeout => $self->startup_timeout,
             x11 => $self->x11, service_command => $self->service_command, components => $self->components,
             autostart => $self->autostart, autostart_terminal => $self->autostart_terminal };
}

1;

__END__

=head1 NAME

PXDE::Session::Config - Read and check session settings

=head1 SYNOPSIS

  use PXDE::Session::Config;
  my $config = PXDE::Session::Config->new(
      window_manager => ['xfwm4'],
      shutdown_timeout => 5,
  );
  my $from_file = PXDE::Session::Config->load('/tmp/session.json');

=head1 DESCRIPTION

This class holds the settings for a PXDE session. It does not start
programs or connect to X11. Bad or unknown settings raise an error.
The file must be a UTF-8 JSON object no larger than 64 KiB.

=head1 METHODS

=head2 new

Build settings from named arguments. C<window_manager> is a list of
command arguments. It defaults to C<['xfwm4']>. No shell is used.
Arguments must fit in byte strings. The command name cannot be empty.

C<shutdown_timeout> is the time in seconds to wait after asking a
child to stop. It defaults to 5 and must be between 0.01 and 60.

C<x11> defaults to 0 for mock process tests. Set it to 1 for an X11
session. C<startup_timeout> defaults to 10 seconds and must be between
0.01 and 60. It limits the wait for the window manager to become ready.

C<service_command> is optional. Set it to a list such as
C<['pxde-service', '--icon-theme', 'Tango']> to start the shared service.
The session adds its own readiness, runtime directory and X11 options.
Do not supply those options in the list. The default is undef (disabled).

C<components> is an optional ordered list of up to 32 entries. Each
entry has a unique name and a command argument list. For example:

  components => [
      { name => 'panel', command => ['pxde-panel', '--service'] },
  ]

Names start with a letter and may contain letters, digits, underscores
and hyphens (up to 64 characters). The names service and window_manager
are reserved. The default list is empty. Commands must stay in the
foreground. Each configured component is required.

A component can also have C<restart_limit> (0 to 10, default 0) and
C<restart_delay> (0.1 to 60 seconds, default 1). The limit is the total
number of restart attempts allowed during one session, not counting the
first launch. Any unexpected exit can trigger a restart, even exit 0.
A failed initial launch or exhausted restart limit ends the session.

C<autostart> defaults to 0. Set it to 1 to run desktop files from the
XDG autostart folders. C<autostart_terminal> is the command prefix for
entries that need a terminal. It defaults to C<['xterm', '-e']>.

=head2 desktop_defaults

Return the settings for a normal PXDE X11 login: XFWM4, the shared
service, the panel with up to three restarts, and XDG autostart. These
settings are used by C<pxde-session --session>, not by C<new> alone.

=head2 load($path, %defaults)

Read settings from the given file. Missing files and bad JSON are errors.
File settings override any supplied defaults. Other missing settings use
the built-in defaults.

=head2 default_path

Return the session.json path in the pxde folder under XDG_CONFIG_HOME.
If that variable is missing or relative, use ~/.config instead.

=head2 window_manager

Return a copy of the command argument list.

=head2 shutdown_timeout

Return the shutdown delay in seconds.

=head2 x11

Return whether X11 readiness checks are enabled.

=head2 startup_timeout

Return the startup deadline in seconds.

=head2 service_command

Return a copy of the service command or undef if disabled.

=head2 components

Return a deep copy of the ordered component list.

=head2 autostart

Return whether XDG autostart is enabled.

=head2 autostart_terminal

Return a copy of the terminal command prefix.

=head2 as_hash

Return a copy of the settings as a hash reference.

=head1 LICENSE

MIT. See the LICENSE file.

=cut
