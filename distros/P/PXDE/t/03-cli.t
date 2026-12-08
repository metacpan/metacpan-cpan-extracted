use v5.36;
use Test::More;
use File::Temp qw(tempdir);
sub cli (@args) {
    open my $out, '-|', $^X, '-Ilib', 'bin/pxde', @args or die $!;
    local $/;
    my $text = <$out>;
    close $out;
    return ($? >> 8, $text // '');
}
my ($status, $text) = cli('--version');
is($status, 0, 'version exits successfully');
like($text, qr/PXDE 0\.002/, 'new version');
($status, $text) = cli('--help');
like($text, qr/--doctor/, 'help lists doctor');
($status, $text) = cli('--version', '--setup');
is($status, 2, 'conflicting actions refused');
($status, $text) = cli('--check');
is($status, 2, 'check needs session');
my $tmp = tempdir(CLEANUP => 1);
local $ENV{PATH} = $tmp;
($status, $text) = cli('--doctor');
is($status, 1, 'missing system dependencies return failure');
like($text, qr/ERROR\s+xfwm4/, 'diagnostic reports missing window manager');
($status, $text) = cli('--components');
like($text, qr/PXDE::Session\s+.+minimum 0\.001/, 'session version listed');
done_testing;
