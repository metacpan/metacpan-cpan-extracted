package PXDE::Service::Endpoint;
use v5.36;
use Fcntl qw(O_RDONLY O_RDWR O_CREAT O_NOFOLLOW O_NONBLOCK LOCK_EX LOCK_NB
    S_ISDIR S_ISREG S_ISSOCK);
use Socket qw(AF_UNIX SOCK_STREAM SOCK_NONBLOCK SOCK_CLOEXEC SOL_SOCKET SO_PEERCRED pack_sockaddr_un);
use Errno qw(ENOENT ECONNREFUSED);
use File::Spec;
use Exporter 'import';
our @EXPORT_OK = qw(socket_path acquire_lock peer_uid);

sub _runtime ($dir) {
    $dir //= $ENV{XDG_RUNTIME_DIR};
    die "XDG_RUNTIME_DIR is required\n" unless defined($dir) && length($dir);
    die "Runtime directory must be absolute\n" unless File::Spec->file_name_is_absolute($dir);
    $dir =~ s{/+\z}{} unless $dir eq '/';
    my @s = lstat($dir);
    die "Runtime directory must be a real directory owned by this user with mode 0700\n"
        unless @s && S_ISDIR($s[2]) && $s[4] == $< && ($s[2] & 07777) == 0700;
    return $dir;
}

sub socket_path ($dir = undef) {
    my $path = File::Spec->catfile(_runtime($dir), 'pxde-service.sock');
    use bytes;
    die "Socket path is too long or contains a NUL\n"
        if length($path) > 107 || index($path, "\0") >= 0;
    return $path;
}

sub acquire_lock ($path) {
    die "The service must run as a desktop user, not root\n" if !$< || !$> || $< != $>;
    my $lock = "$path.lock";
    sysopen(my $fh, $lock, O_RDWR | O_CREAT | O_NOFOLLOW | O_NONBLOCK, 0600)
        or die "Cannot open service lock: $!\n";
    my @s = stat($fh);
    die "Unsafe service lock\n" unless @s && S_ISREG($s[2])
        && $s[4] == $< && ($s[2] & 07777) == 0600 && $s[3] == 1;
    flock($fh, LOCK_EX | LOCK_NB) or die "Service lock is held: $!\n";

    # A crash can leave the socket behind. Do not unlink a live listener,
    # a symlink, or any other file. Keep the lock for the entire service life.
    my @old = lstat($path);
    if (@old) {
        die "Unsafe existing socket path\n" unless S_ISSOCK($old[2])
            && $old[4] == $< && ($old[2] & 07777) == 0600;
        socket(my $probe, AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0)
            or die "Cannot create socket probe: $!\n";
        die "Service socket is already active\n" if connect($probe, pack_sockaddr_un($path));
        die "Cannot confirm stale service socket: $!\n" unless $! == ECONNREFUSED;
        my @now = lstat($path);
        die "Service socket changed during startup\n" unless @now
            && $old[0] == $now[0] && $old[1] == $now[1];
        unlink($path) or die "Cannot remove stale service socket: $!\n";
    } else {
        die "Cannot inspect service socket: $!\n" unless $! == ENOENT;
    }
    return $fh;
}

sub peer_uid ($fh) {
    return undef unless defined $fh;
    my $cred = getsockopt($fh, SOL_SOCKET, SO_PEERCRED);
    return undef unless defined($cred) && length($cred) == 12;
    my ($pid, $uid, $gid) = unpack('i I I', $cred);
    return $uid;
}

1;
__END__

=head1 NAME

PXDE::Service::Endpoint - Local socket path and access checks

=head1 DESCRIPTION

Internal helpers for the desktop service. The socket lives in the user's
private XDG runtime directory. A lock stops two service processes from
taking the same socket. Linux peer credentials identify the user on the
other end of a connection.

=head1 FUNCTIONS

=head2 socket_path($runtime_dir = undef)

Return the socket path. The directory must be absolute, owned by the
current user and have mode 0700. A final symlink is not allowed.
The default is C<XDG_RUNTIME_DIR>.

=head2 acquire_lock($path)

Lock the service endpoint and remove a confirmed stale socket, if any.
Keep the returned handle open until after the listener has closed.
The lock file is intentionally left on disk to avoid lock races.

=head2 peer_uid($socket)

Return the Linux peer user ID, or undef if it cannot be read.

=cut
