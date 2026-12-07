package PXDESessionTestBus;
use v5.36;
use POSIX ();
use IO::Select;
use File::Temp qw(tempfile);
use Test::More;

sub start ($class) {
    my ($bin) = grep { -f $_ && -x $_ }
        map { "$_/dbus-daemon" } split /:/, ($ENV{PATH} // '');
    unless ($bin) {
        die "dbus-daemon required by PXDE_SESSION_REQUIRE_X11\n"
            if $ENV{PXDE_SESSION_REQUIRE_X11};
        plan skip_all => 'Install dbus-daemon for private XFWM4 tests';
    }

    pipe my $read, my $write or die "pipe: $!";
    my ($log) = tempfile(UNLINK => 1);
    my $pid = fork();
    die "fork: $!" unless defined $pid;
    if (!$pid) {
        close $read;
        open STDOUT, '>&', $write or POSIX::_exit(125);
        close $write;
        open STDERR, '>&', $log or POSIX::_exit(125);
        exec $bin, '--session', '--nofork', '--print-address=1',
            "--address=unix:path=$ENV{XDG_RUNTIME_DIR}/bus"
            or POSIX::_exit(126);
    }
    close $write;
    my $self = bless { pid => $pid, owner => $$ }, $class;
    die "Private D-Bus startup timed out\n"
        unless IO::Select->new($read)->can_read(15);
    my $address = <$read>;
    close $read;
    unless (defined $address && $address =~ /\Aunix:[^\r\n]+\n\z/) {
        seek $log, 0, 0;
        read $log, my $message, 4000;
        die "Private D-Bus startup failed: $message\n";
    }
    chomp $address;
    $self->{address} = $address;
    return $self;
}

sub address ($self) { $self->{address} }

sub stop ($self) {
    return unless $self->{pid} && $self->{owner} == $$;
    my $pid = delete $self->{pid};
    kill 'TERM', $pid;
    waitpid $pid, 0;
}

sub DESTROY ($self) { $self->stop }
sub CLONE_SKIP { 1 }
1;
