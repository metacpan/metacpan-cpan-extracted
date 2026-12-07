package PXDE::Session::Control;
use v5.36;
use File::Spec;
use Fcntl qw(O_RDWR O_CREAT O_NOFOLLOW O_NONBLOCK LOCK_EX LOCK_NB
    S_ISDIR S_ISREG S_ISSOCK F_GETFD F_SETFD FD_CLOEXEC);
use Socket qw(AF_UNIX SOCK_DGRAM SOCK_NONBLOCK SOCK_CLOEXEC pack_sockaddr_un);
use Errno qw(ENOENT ECONNREFUSED);
use Linux::Event::IO::Sock::Dgram;

my $request = "PXDE-LOGOUT 1\n";

sub _path {
    die "Session control must run as a desktop user, not root\n"
        if !$< || !$> || $< != $>;
    my $dir = $ENV{XDG_RUNTIME_DIR};
    die "An absolute XDG_RUNTIME_DIR is required for session control\n"
        unless defined($dir) && File::Spec->file_name_is_absolute($dir);
    $dir =~ s{/+\z}{} unless $dir eq '/';
    my @s = lstat($dir);
    die "Session runtime directory must be owned by this user with mode 0700\n"
        unless @s && S_ISDIR($s[2]) && $s[4] == $< && ($s[2] & 07777) == 0700;
    my $path = File::Spec->catfile($dir, 'pxde-session.sock');
    use bytes;
    die "Session socket path is too long or contains NUL\n"
        if length($path) > 107 || index($path, "\0") >= 0;
    return $path;
}

sub _socket_stat ($path) {
    my @s = lstat($path);
    if (!@s) {
        die "Cannot inspect session socket: $!\n" unless $! == ENOENT;
        return;
    }
    die "Unsafe session socket path\n"
        unless S_ISSOCK($s[2]) && $s[4] == $< && ($s[2] & 07777) == 0600;
    return @s;
}

sub _socket {
    socket(my $fh, AF_UNIX, SOCK_DGRAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0)
        or die "Cannot create session socket: $!\n";
    return $fh;
}

sub _lock ($path) {
    sysopen(my $fh, "$path.lock", O_RDWR | O_CREAT | O_NOFOLLOW | O_NONBLOCK, 0600)
        or die "Cannot open session lock: $!\n";
    my @s = stat($fh);
    die "Unsafe session lock\n" unless @s && S_ISREG($s[2]) && $s[4] == $<
        && ($s[2] & 07777) == 0600 && $s[3] == 1;
    my $flags = fcntl($fh, F_GETFD, 0);
    die "Cannot protect session lock: $!\n"
        unless defined($flags) && fcntl($fh, F_SETFD, $flags | FD_CLOEXEC);
    flock($fh, LOCK_EX | LOCK_NB) or die "A PXDE session already owns this runtime directory\n";
    my @old = _socket_stat($path);
    if (@old) {
        my $probe = _socket();
        die "Session socket is already active\n" if connect($probe, pack_sockaddr_un($path));
        die "Cannot confirm stale session socket: $!\n" unless $! == ECONNREFUSED;
        my @now = _socket_stat($path);
        die "Session socket changed during startup\n"
            unless @now && $old[0] == $now[0] && $old[1] == $now[1];
        unlink($path) or die "Cannot remove stale session socket: $!\n";
    }
    return $fh;
}

sub new ($class, %args) {
    my $path = _path();
    my $lock = _lock($path);
    my $cb = $args{on_logout};
    my $socket = Linux::Event::IO::Sock::Dgram->new(
        loop => $args{loop}, unix => $path, permissions => 0600,
        unlink_on_close => 1, max_datagram_size => 64, max_datagrams_per_tick => 8,
        on_datagram => sub ($socket, $payload, $peer) {
            $cb->() if $payload eq $request;
        },
        on_error => sub ($socket, $error) { warn "Session control: $error\n" },
    );
    return bless { socket => $socket, lock => $lock, owner => $$ }, $class;
}

sub logout ($class) {
    my $path = _path();
    die "No PXDE session control socket in this runtime directory\n" unless _socket_stat($path);
    my $fh = _socket();
    connect($fh, pack_sockaddr_un($path)) or die "Cannot connect to PXDE session: $!\n";
    my $n = send($fh, $request, 0);
    die "Cannot send logout request: $!\n" unless defined($n) && $n == length($request);
    return 1;
}

sub close ($self) {
    return unless $$ == $self->{owner};
    if (my $socket = delete $self->{socket}) { $socket->close }
    if (my $lock = delete $self->{lock}) { close $lock }
    return;
}

sub DESTROY ($self) { local $@; eval { $self->close } }

1;
__END__

=head1 NAME

PXDE::Session::Control - Local logout control

=head1 DESCRIPTION

Internal helper. A session can listen on a private Unix datagram socket
in XDG_RUNTIME_DIR. The directory must belong to the desktop user and
have mode 0700. The socket has mode 0600. A lock prevents two sessions
from using the same endpoint. The only accepted command requests logout.

A successful send means the kernel accepted the request, not that logout
has finished. The session owns shutdown and waits for its managed children.
The socket closes before the lock is released. The lock file stays on disk
so later sessions can safely reuse it.

=cut
