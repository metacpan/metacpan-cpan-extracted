package Server;
use strict;
use warnings;
use POSIX ();
use IO::Select;
use File::Temp qw(tempfile);
use Test::More;
sub start {
    my $bin = $ENV{PXDE_XCB_XVFB} || 'Xvfb';
    if ($bin !~ m{/}) {
        ($bin) = grep { -x $_ } map { "$_/$bin" } split /:/, $ENV{PATH};
    }
    if (!$bin || !-x $bin) {
        die "Xvfb is required by PXDE_XCB_REQUIRE_XVFB\n" if $ENV{PXDE_XCB_REQUIRE_XVFB};
        plan skip_all => 'Set PXDE_XCB_XVFB or install Xvfb for integration tests';
    }
    pipe my $read, my $write or die $!;
    my ($log, $path) = tempfile(UNLINK => 1);
    my $pid = fork();
    die $! unless defined $pid;
    if (!$pid) {
        close $read;
        open STDOUT, '>&', $write or POSIX::_exit(125);
        close $write;
        open STDERR, '>&', $log or POSIX::_exit(125);
        my @transport = $ENV{PXDE_XCB_TEST_TCP}
            ? ('-nolisten', 'unix', '-nolisten', 'local', '-listen', 'tcp')
            : ('-nolisten', 'tcp');
        exec $bin, '-displayfd', '1', @transport, '-ac', '-noreset',
            '-screen', '0', '800x600x24', '-screen', '1', '640x480x24'
            or POSIX::_exit(126);
    }
    close $write;
    my $self = bless { pid => $pid, owner => $$, log => $log }, __PACKAGE__;
    if (!IO::Select->new($read)->can_read(15)) {
        $self->stop;
        die "Xvfb startup timed out\n";
    }
    my $number = <$read>;
    close $read;
    unless (defined $number && $number =~ /^(\d+)\s*$/) {
        seek $log, 0, 0;
        die "Xvfb startup failed: " . do { read $log, my $message, 4000; $message };
    }
    $self->{display} = ($ENV{PXDE_XCB_TEST_TCP} ? "127.0.0.1" : "") . ":$1";
    return $self;
}
sub CLONE_SKIP { 1 }
sub display { $_[0]{display} }
sub stop {
    my ($self) = @_;
    return unless $self->{owner} == $$ && $self->{pid};
    kill 'TERM', $self->{pid};
    waitpid $self->{pid}, 0;
    delete $self->{pid};
}
sub DESTROY { $_[0]->stop }
1;
