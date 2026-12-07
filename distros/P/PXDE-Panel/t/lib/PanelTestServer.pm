package PanelTestServer;
# Based on the test display helper in haxmeister/perl-PXDE-X11 (MIT).
use v5.36;
use POSIX ();
use IO::Select;
use File::Temp qw(tempfile);
use Test::More;

sub start ($class) {
    # Only an explicitly supplied disposable display can override Xvfb.
    return bless { display => $ENV{PXDE_PANEL_TEST_DISPLAY} }, $class
        if $ENV{PXDE_PANEL_TEST_DISPLAY};
    my $bin = $ENV{PXDE_PANEL_XVFB} || 'Xvfb';
    if ($bin !~ m{/}) {
        ($bin) = grep { -f $_ && -x $_ } map { "$_/$bin" }
            split /:/, ($ENV{PATH} // '');
    }
    unless ($bin && -f $bin && -x $bin) {
        die "Xvfb required by PXDE_PANEL_REQUIRE_XVFB\n"
            if $ENV{PXDE_PANEL_REQUIRE_XVFB};
        plan skip_all => 'Install Xvfb or set PXDE_PANEL_XVFB for integration tests';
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
        exec $bin, '-displayfd', '1', '-nolisten', 'tcp', '-ac', '-noreset',
            '-screen', '0', '800x600x24' or POSIX::_exit(126);
    }
    close $write;
    my $self = bless { pid => $pid, owner => $$ }, $class;
    die "Xvfb startup timed out\n" unless IO::Select->new($read)->can_read(15);
    my $number = <$read>;
    close $read;
    unless (defined $number && $number =~ /\A(\d+)\s*\z/) {
        seek $log, 0, 0;
        read $log, my $message, 4000;
        die "Xvfb startup failed: $message\n";
    }
    $self->{display} = ":$1";
    return $self;
}
sub display ($self) { $self->{display} }
sub stop ($self) {
    return unless $self->{pid} && $self->{owner} == $$;
    my $pid = delete $self->{pid};
    kill 'TERM', $pid;
    waitpid $pid, 0;
}
sub DESTROY ($self) { $self->stop }
sub CLONE_SKIP { 1 }
1;
