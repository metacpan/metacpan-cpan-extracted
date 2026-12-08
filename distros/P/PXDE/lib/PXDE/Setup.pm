package PXDE::Setup;
use v5.36;
use PXDE;
use File::Spec;
use File::Basename qw(dirname);
use File::Path qw(make_path);
use Fcntl qw(O_WRONLY O_CREAT O_EXCL O_NOFOLLOW S_ISDIR);
use Errno qw(EEXIST);
use JSON::PP ();

our $VERSION = '0.002';

sub components ($class) {
    my $req = PXDE->requirements;
    return [map {
        my $module = $_;
        (my $file = $module) =~ s{::}{/}g;
        $file .= '.pm';
        my ($installed, $error);
        my $ok = eval {
            require $file;
            $installed = $module->VERSION;
            $module->VERSION($req->{$module});
            1;
        };
        $error = _load_error($module, $file, $req->{$module}, $installed, "$@") unless $ok;
        { module => $module, minimum => $req->{$module},
          installed => defined($installed) ? "$installed" : undef,
          ok => $ok ? 1 : 0, error => $error };
    } sort keys %$req];
}

# Keep useful loader errors, but do not print the whole Perl search path.
sub _load_error ($module, $file, $minimum, $installed, $error) {
    return "Not installed (need $minimum)" if !defined($installed)
        && $error =~ /\ACan't locate \Q$file\E in \@INC\b/;
    return "Installed $installed; need $minimum or newer" if defined($installed)
        && $error =~ /\A\Q$module\E version .* required--this is only version /;
    $error =~ s/\s+\(\@INC (?:entries checked|contains):[^\n]*\)//g;
    $error =~ s/\s+at [^\n]+? line \d+\.?(?=\n|\z)//g;
    $error =~ s/\s+\z//;
    return length($error) ? $error : 'Cannot load module';
}

sub find_program ($class, $name, @extra) {
    return undef unless defined($name) && length($name);
    if (File::Spec->file_name_is_absolute($name)) {
        return -f $name && -x $name ? $name : undef;
    }
    return undef if $name =~ m{/};
    for my $dir (@extra, File::Spec->path) {
        next unless defined($dir) && File::Spec->file_name_is_absolute($dir);
        my $path = File::Spec->catfile($dir, $name);
        return $path if -f $path && -x $path;
    }
    return undef;
}

sub doctor ($class, %args) {
    my @extra = @{$args{bin_dirs} // []};
    my @checks;
    for my $c (@{$class->components}) {
        push @checks, { name => $c->{module}, ok => $c->{ok}, required => 1,
            detail => $c->{ok} ? "$c->{installed} (minimum $c->{minimum})"
                : $c->{error} // 'Cannot load module' };
    }
    for my $name (qw(xfwm4 pxde-session pxde-service pxde-panel xterm dbus-run-session Xephyr)) {
        my $path = $class->find_program($name, @extra);
        push @checks, { name => $name, ok => $path ? 1 : 0,
            required => $name !~ /\A(?:xterm|dbus-run-session|Xephyr)\z/ ? 1 : 0,
            detail => $path // 'Not found on PATH' };
    }
    my $dir = $ENV{XDG_RUNTIME_DIR};
    my @s = defined($dir) && File::Spec->file_name_is_absolute($dir) ? lstat($dir) : ();
    my $runtime_ok = @s && S_ISDIR($s[2]) && $s[4] == $< && ($s[2] & 07777) == 0700;
    push @checks, { name => 'XDG_RUNTIME_DIR', ok => $runtime_ok ? 1 : 0,
        required => 0, detail => $runtime_ok ? $dir : 'Login needs a private user directory (0700)' };
    for my $name (qw(DISPLAY DBUS_SESSION_BUS_ADDRESS)) {
        my $set = length($ENV{$name} // '') ? 1 : 0;
        push @checks, { name => $name, ok => $set, required => 0,
            detail => $set ? 'Set' : 'Not set; check inside an X11 login session' };
    }
    push @checks, { name => 'desktop user', ok => $< && $< == $> ? 1 : 0,
        required => 0, detail => $< && $< == $> ? 'Normal user' : 'Do not start PXDE as root' };
    return \@checks;
}

sub _write_new ($path, $text) {
    my $fh;
    unless (sysopen($fh, $path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600)) {
        return 'kept' if $! == EEXIST;
        die "Cannot create $path: $!\n";
    }
    binmode($fh, ':raw');
    my $ok = print {$fh} $text;
    my $closed = close $fh;
    unless ($ok && $closed) {
        my $error = "$!";
        unlink $path;
        die "Cannot write $path: $error\n";
    }
    return 'created';
}

sub setup ($class, %args) {
    die "Run setup as your desktop user, not root\n" unless $< && $< == $>;
    require PXDE::Session::Config;
    my $config = PXDE::Session::Config->default_path;
    my $dir = dirname($config);
    my $launcher = $args{executable};
    die "An absolute PXDE executable path without spaces or special characters is required\n"
        unless defined($launcher) && $launcher =~ m{\A/[A-Za-z0-9_./+-]+\z}
            && -f $launcher && -x $launcher;
    make_path($dir, {mode => 0700}) unless -d $dir;
    my @s = lstat($dir);
    die "Unsafe PXDE settings directory: $dir\n"
        unless @s && S_ISDIR($s[2]) && $s[4] == $< && !($s[2] & 0022);
    my $settings = PXDE::Session::Config->new(PXDE::Session::Config->desktop_defaults)->as_hash;
    my @extra = @{$args{bin_dirs} // []};
    for my $cmd ($settings->{window_manager}, $settings->{service_command},
                 $settings->{autostart_terminal}, map { $_->{command} } @{$settings->{components}}) {
        next unless $cmd;
        my $path = $class->find_program($cmd->[0], @extra);
        $cmd->[0] = $path if defined $path;
    }
    my $entry = File::Spec->catfile($dir, 'pxde.desktop');
    my $json = JSON::PP->new->utf8->canonical->pretty->encode($settings);
    my $desktop = "[Desktop Entry]\nType=Application\nName=PXDE\n"
        . "Comment=Perl-based X11 desktop environment\nExec=$launcher --session\n"
        . "TryExec=$launcher\nDesktopNames=PXDE\n";
    return [
        { path => $config, status => _write_new($config, $json) },
        { path => $entry, status => _write_new($entry, $desktop) },
    ];
}

1;
__END__

=head1 NAME

PXDE::Setup - Check and prepare a PXDE installation

=head1 DESCRIPTION

These helpers support the C<pxde> command. They do not open a window,
start a session or change system settings.

=head1 METHODS

=head2 components

    my $rows = PXDE::Setup->components;
    for my $row (@$rows) {
        say $row->{module}, ': ', $row->{installed} // 'not loaded';
    }

Return an array reference of hash references. Each has C<module>,
C<minimum>, C<installed>, C<ok> and C<error> fields. C<installed> is
the loaded version, or undef if it could not be loaded. C<ok> is 1
when the module meets the version requirement, or 0 if it fails.
C<error> explains a failed check.

=head2 find_program($name, @extra)

Find an executable in the given absolute folders and PATH. Relative
PATH entries are ignored. Return an absolute path or undef.

=head2 doctor(bin_dirs => \@folders)

Return an array reference of checks for modules, programs and login
settings. Each check has C<name>, C<ok>, C<required> and C<detail>
fields. C<ok> is 1 on success or 0 on failure. C<required> is 1 for
a required check and 0 for an optional check. C<detail> explains the
result. The optional C<bin_dirs> list adds folders to the program search.
Optional checks may fail outside a graphical session. This does not
test whether OpenGL or X11 works.

=head2 setup(executable => $path, bin_dirs => \@folders)

Create session.json and a sample pxde.desktop under
C<$XDG_CONFIG_HOME/pxde> (or C<~/.config/pxde>). The executable must be the absolute path to pxde,
without spaces or special characters. Existing files are kept,
including symlinks. Return records with path and status (created or
kept). Run as a normal user. This does not install a system login entry.

=head1 LICENSE

MIT. See the LICENSE file.

=cut
