#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Config;
use File::Spec;
use File::Temp ();
use Crypt::Symmetric::Primitives qw(blake2b seal);

# A program run under -T marks what came from outside it. A scalar that
# carries that mark and nothing else is read where it stands, without the
# copy that a scalar whose value is fetched is given: a copy of every input
# would double them all. The mark is only made by a perl started with -T, so
# the calls are made in one, and its answers are held to the ones made here.

plan skip_all => 'this perl was built with no taint mode'
    if exists $Config{taint_support} && !$Config{taint_support};

my @perl = ($^X, '-T', map { '-I' . File::Spec->rel2abs($_) } grep { !ref && -d } @INC);
my $dir  = File::Temp::tempdir(CLEANUP => 1);
my $null = File::Spec->devnull;

open my $script, '>', "$dir/marked.pl" or die "cannot write $dir/marked.pl: $!";
print {$script} <<'SCRIPT';
use strict;
use warnings;
use Scalar::Util ();
use overload ();
use Crypt::Symmetric::Primitives;
$| = 1;

# Nothing at all, and marked: the name this perl was started by came from
# outside, and so does any part of it.
my $outside = substr($^X, 0, 0);
my $data    = 'the data' . $outside;
my $key     = ('k' x 32) . $outside;
my $nonce   = ('n' x 24) . $outside;
my $number  = 0 + ('8' . $outside);

# Two that carry something else of perl's beside the mark, hung on in each
# order: these are copied as any scalar that is fetched is.
my $marked_last = 'the data';
pos($marked_last) = 2;
$marked_last .= $outside;
my $marked_first = 'the data' . $outside;
pos($marked_first) = 2;

# Two that have to be copied before they can be read as bytes: marked text
# held in its longer form, and an object that gives marked text when it is
# asked for its own. The copy is marked as its source was.
my $longer = "caf\xe9" . $outside;
utf8::upgrade($longer);
overload::OVERLOAD('Marked::Text', '""' => sub { $_[0]{text} }, fallback => 1);
my $object = bless { text => 'the data' . $outside }, 'Marked::Text';

print 'marked: ', join(' ', map { Scalar::Util::tainted($_) ? 1 : 0 } $data, $key, $nonce, $number, $marked_last, $marked_first), "\n";
print unpack('H*', Crypt::Symmetric::Primitives::blake2b($data, 32, $key)), "\n";
print unpack('H*', Crypt::Symmetric::Primitives::seal($key, $nonce, $data)), "\n";
print length(Crypt::Symmetric::Primitives::random_bytes($number)), "\n";
print unpack('H*', Crypt::Symmetric::Primitives::blake2b($marked_last, 32)), "\n";
print unpack('H*', Crypt::Symmetric::Primitives::blake2b($marked_first, 32)), "\n";
print unpack('H*', Crypt::Symmetric::Primitives::blake2b($longer, 32)), "\n";
print unpack('H*', Crypt::Symmetric::Primitives::blake2b($object, 32)), "\n";
print 'still marked: ', join(' ', map { Scalar::Util::tainted($_) ? 1 : 0 } $data, $key, $nonce, $number, $longer, "$object"), "\n";
SCRIPT
close $script or die "cannot write $dir/marked.pl: $!";

# The child is started with no shell between, and what it says and what it
# complains of go to a file each. Its three streams are this test's own for
# as long as it runs, which needs nothing that perl 5.10 does not have.
open my $kept_in,  '<&', \*STDIN  or die "cannot keep STDIN: $!";
open my $kept_out, '>&', \*STDOUT or die "cannot keep STDOUT: $!";
open my $kept_err, '>&', \*STDERR or die "cannot keep STDERR: $!";
open STDIN,  '<', $null             or die "cannot read $null: $!";
open STDOUT, '>', "$dir/said"       or die "cannot write $dir/said: $!";
open STDERR, '>', "$dir/complained" or die "cannot write $dir/complained: $!";
my $ran = system { $perl[0] } @perl, "$dir/marked.pl";
my $status = $ran == -1 ? "not started: $!" : $? & 127 ? 'signal ' . ($? & 127) : $? >> 8;
open STDIN,  '<&', $kept_in  or die "cannot put STDIN back: $!";
open STDOUT, '>&', $kept_out or die "cannot put STDOUT back: $!";
open STDERR, '>&', $kept_err or die "cannot put STDERR back: $!";
close $_ for $kept_in, $kept_out, $kept_err;
my (@said, @complained);
for my $pair ([ said => \@said ], [ complained => \@complained ]) {
    open my $read, '<', "$dir/$pair->[0]" or die "cannot read $dir/$pair->[0]: $!";
    @{ $pair->[1] } = map { (my $line = $_) =~ s/\s+\z//; $line } <$read>;
    close $read;
}

is($status, 0, 'a perl started with -T makes the calls') or diag join "\n", @said, @complained;
is($said[0], 'marked: 1 1 1 1 1 1', 'and every argument it gives them is marked as from outside');
is($said[1], unpack('H*', blake2b('the data', 32, 'k' x 32)), 'marked data under a marked key gives the hash that unmarked ones give');
is($said[2], unpack('H*', seal('k' x 32, 'n' x 24, 'the data')), 'a marked key, nonce and message give the same seal');
is($said[3], 8, 'a marked number is the number');
is($said[4], unpack('H*', blake2b('the data', 32)), 'a scalar that was marked after something else was hung on it is read as it is');
is($said[5], unpack('H*', blake2b('the data', 32)), 'and so is one that was marked before');
is($said[6], unpack('H*', blake2b("caf\xe9", 32)), 'marked text held in its longer form is read as the bytes it is');
is($said[7], unpack('H*', blake2b('the data', 32)), 'and so is the marked text an object gives for itself');
is($said[8], 'still marked: 1 1 1 1 1 1', 'none of them has lost its mark by being read');

done_testing;
