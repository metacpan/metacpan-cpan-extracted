#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Temp ();
use Picture::Lock;

# "Unlocked on another machine" is a promise about every pair of machines: a
# file locked on an arm64 Mac must open on a 32 bit big-endian box, and the
# other way. So each system this was built on locked one tree and stored one
# password, with the same picture and the same clicks, and those files are
# kept in t/data/cross under the name of the perl that made them. Every
# system that runs this opens every one of them.
#
# A hash or a key that differed by one bit between two of them would not be
# a failed test. It would be a directory that cannot be opened.

require './t/cross-kinds.pl';

# The systems whose files ship. More may be there while the matrix runs, and
# they are opened too.
my @ship = qw(
    aarch64-linux-gnu-thread-multi-5.36.3
    aarch64-linux-ld-5.40.2
    aarch64-linux-thread-multi-5.10.1
    aarch64-linux-thread-multi-5.12.5
    aarch64-linux-thread-multi-5.14.4
    aarch64-linux-thread-multi-5.20.3
    darwin-thread-multi-2level-5.42.0
    i686-linux-5.36.3
    i686-linux-gnu-thread-multi-64int-5.36.0
    s390x-linux-gnu-thread-multi-5.36.0
    x86_64-linux-ld-5.40.2
);

my $supported = Picture::Lock::_container_supported();
my %message   = Picture::Lock::_errors();
my @secret    = (image_bytes => cross_picture(), clicks => cross_clicks());
my @other     = (image_bytes => cross_picture(), clicks => cross_wrong());
my $modes     = $^O ne 'MSWin32';

my %locked = map { File::Basename::basename($_, '.plock')    => $_ } glob 't/data/cross/*.plock';
my %stored = map { File::Basename::basename($_, '.password') => $_ } glob 't/data/cross/*.password';

plan skip_all => 'no system has made its files of the cross test yet' unless %locked || %stored || @ship;

for my $system (@ship) {
    ok($locked{$system} && $stored{$system}, "$system: its locked file and its stored password ship");
}
is(join(' ', sort keys %locked), join(' ', sort keys %stored), 'every system that locked a tree stored a password, and the other way');

sub said {
    my ($code) = @_;
    return 'no croak' if eval { $code->(); 1 };
    (my $why = $@) =~ s/ at \S+ line \d+\.\n\z//;
    return $why;
}

for my $system (sort keys %stored) {
    open my $in, '<', $stored{$system} or die "cannot read $stored{$system}: $!";
    chomp(my $string = <$in> // '');
    close $in;
    like($string, qr/\A\$piclock\$v=1\$m=1024,t=1,p=1,r=13,n=5\$/, "$system: its stored password says what it was made with");
    is(Picture::Lock::validate_password($string, @secret), 1, "$system: the password it stored validates here");
    is(Picture::Lock::validate_password($string, @other), '', "$system: and not for another click");
}

SKIP: {
    skip 'this build cannot lock a directory', 1 unless $supported;
    skip 'the locked files are opened on Windows by t/57-windows.t, which knows what Windows makes of a link and a mode', 1 if $^O eq 'MSWin32';
    for my $system (sort keys %locked) {
        my $file = $locked{$system};
        my $info = Picture::Lock->info($file);
        is(join(' ', map { "$_ $info->{$_}" } qw(version holds inside memory passes lanes clicks radius passphrase)),
            'version 1 holds directory inside 0 memory 8192 passes 1 lanes 1 clicks 5 radius 13 passphrase 0',
            "$system: its locked file says in the clear what every other's says");

        my $whole = eval { Picture::Lock->verify(from => $file, @secret) };
        my $links = $whole && $whole->{records} == 9 ? 1 : 0;
        is(join(' ', map { $whole->{$_} // 'none' } qw(holds records bytes)), 'directory ' . (8 + $links) . ' 200022',
            "$system: it is read whole here, and holds the tree");
        is(said(sub { Picture::Lock->verify(from => $file, @other) }), $message{PICLOCK_E_UNLOCK},
            "$system: and another click does not open it");

        my $dir = File::Temp::tempdir(CLEANUP => 1);
        is(said(sub { Picture::Lock->unlock(from => $file, to => "$dir/back", @secret) }), 'no croak', "$system: it unlocks here");
        is(join("\n", eval { cross_seen("$dir/back", $modes) }), join("\n", cross_expected($links, $modes)),
            "$system: to every name, every byte, every mode and every time that was locked");
    }
}

done_testing;
