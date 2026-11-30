#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Spec;
use File::Temp ();

# Picture::Lock is built on Crypt::Symmetric::Primitives. As it loads it asks
# that module for the table of functions its engine calls for the hash, the
# password hash and the seal. A module loads once, so each load here is in a
# perl of its own, which says what happened and is read.
#
# Where the table cannot be had the load is refused. Perl has the functions
# of this module by then, and a program that caught the refusal can call one.
# Such a call must croak. It used to follow a pointer that was never set.

my @perl = ($^X, map { '-I' . File::Spec->rel2abs($_) } grep { !ref && -d } @INC);
my $dir  = File::Temp::tempdir(CLEANUP => 1);
my $null = File::Spec->devnull;

# What every one of them does after its own beginning: loads, says how that
# went, and calls four functions that each reach a different part of the
# table.
my $rest = <<'REST';
my $loaded = eval { require Picture::Lock; 1 };
(my $why = $@) =~ s/\s+/ /g;
print $loaded ? "loaded\n" : "refused: $why\n";
print 'its primitives: ', ($INC{'Crypt/Symmetric/Primitives.pm'} ? 'loaded' : 'not loaded'), "\n";
for my $door (
    [ compress    => sub { Picture::Lock::compress('abc' x 100) } ],
    [ _image_hash => sub { Picture::Lock::_image_hash('the picture') } ],
    [ _random     => sub { Picture::Lock::_random(8) } ],
    [ picture     => sub { Picture::Lock::picture(image_bytes => 'not a picture') } ],
) {
    my ($name, $call) = @$door;
    my $answered = eval { $call->(); 1 };
    (my $said = $@) =~ s/ at .* line \d+\.\n\z//s;
    print "$name: ", ($answered ? 'answered' : $said), "\n";
}
print "still running\n";
REST

my $runs = 0;
sub in_a_perl_of_its_own {
    my ($begins) = @_;
    my $stem = "$dir/run" . ++$runs;
    open my $script, '>', "$stem.pl" or die "cannot write $stem.pl: $!";
    print {$script} "use strict;\nuse warnings;\n\$| = 1;\n", $begins, $rest;
    close $script or die "cannot write $stem.pl: $!";
    # Started with no shell, with this test's own three streams turned to one
    # file for as long as it runs and then put back: every perl from 5.10
    # can do that.
    my @command = (@perl, "$stem.pl");
    open my $in_was, '<&', \*STDIN or die "cannot keep standard input: $!";
    open my $out_was, '>&', \*STDOUT or die "cannot keep standard output: $!";
    open my $err_was, '>&', \*STDERR or die "cannot keep standard error: $!";
    open STDIN, '<', $null or die "cannot read $null: $!";
    open STDOUT, '>', "$stem.out" or die "cannot write $stem.out: $!";
    open STDERR, '>&', \*STDOUT or die "cannot write $stem.out: $!";
    system { $command[0] } @command;
    my $wait = $?;
    open STDIN, '<&', $in_was or die "cannot give standard input back: $!";
    open STDOUT, '>&', $out_was or die "cannot give standard output back: $!";
    open STDERR, '>&', $err_was or die "cannot give standard error back: $!";
    close $_ for $in_was, $out_was, $err_was;
    my $status = $wait & 127 ? 'signal ' . ($wait & 127) : $wait >> 8;
    open my $read, '<', "$stem.out" or die "cannot read $stem.out: $!";
    local $/;
    my $said = <$read> // '';
    return ($status, $said);
}

my @doors   = qw(compress _image_hash _random picture);
my $refuses = 'Picture::Lock did not load: Crypt::Symmetric::Primitives gave it no table of functions it can use';

# ---- a load that goes well ---------------------------------------------------

{
    my ($status, $said) = in_a_perl_of_its_own('');
    is("$status|$said",
        "0|loaded\nits primitives: loaded\n" . join('', map { "$_: answered\n" } @doors) . "still running\n",
        'it loads, loading it loads the module it is built on, and its functions answer');
}

# ---- a load that is refused ---------------------------------------------------

my @refused = (
    [ 'Crypt::Symmetric::Primitives is not to be found',
      <<'BEGINS', qr/\Arefused: hidden from this perl /, 'not loaded' ],
BEGIN { unshift @INC, sub { die "hidden from this perl\n" if $_[1] eq 'Crypt/Symmetric/Primitives.pm'; return } }
BEGINS
    [ 'its table is of an earlier version than the one this was built against',
      <<'BEGINS', qr/\Arefused: Crypt::Symmetric::Primitives: version \d+ of the C interface was asked for and this is version 0 /, 'loaded' ],
require Crypt::Symmetric::Primitives;
{
    no warnings qw(redefine once);
    *Crypt::Symmetric::Primitives::_abi_ptr = sub {
        die "Crypt::Symmetric::Primitives: version $_[0] of the C interface was asked for and this is version 0\n";
    };
}
BEGINS
    [ 'it hands over no table',
      <<'BEGINS', qr/\Arefused: Picture::Lock: Crypt::Symmetric::Primitives handed over no table that can be used /, 'loaded' ],
require Crypt::Symmetric::Primitives;
{
    no warnings qw(redefine once);
    *Crypt::Symmetric::Primitives::_abi_ptr = sub { 0 };
}
BEGINS
);

for my $case (@refused) {
    my ($where, $begins, $why, $primitives) = @$case;
    my ($status, $said) = in_a_perl_of_its_own($begins);
    my @lines = split /\n/, $said;
    like($lines[0] // '', $why, "where $where the load is refused, and says why");
    is(join("\n", @lines[ 2 .. $#lines ]), join("\n", (map { "$_: $refuses" } @doors), 'still running'),
        'a function called all the same croaks, each of four that reach the table by a different way, and the perl that called runs on');
    ok($status !~ /signal/ && ($lines[1] // '') eq "its primitives: $primitives", 'and it ended by itself')
        or diag "status $status\n$said";
}

done_testing;
