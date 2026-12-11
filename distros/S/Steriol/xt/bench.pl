#!/usr/bin/env perl
# Compares Steriol with Sereal (Perl page against Sereal, the same
# options), when Sereal can be loaded; skips cleanly otherwise.
#
#   perl -Mblib xt/bench.pl [rounds] [seconds per round]
#   perl -Mblib -Mblib=/path/to/Sereal/Encoder -Mblib=/path/to/Sereal/Decoder xt/bench.pl
#
# Every case is timed in several rounds; the median rate counts. The
# machine load is printed before and after: on a busy machine the numbers
# are noise.
use v5.36;
use Time::HiRes qw(time);
use Steriol::Encoder;
use Steriol::Decoder;

my $rounds  = shift // 5;
my $seconds = shift // 0.3;
unless (eval { require Sereal::Encoder; require Sereal::Decoder; 1 }) {
    say 'Sereal::Encoder and Sereal::Decoder are not available: benchmark skipped.';
    exit 0;
}

sub load () {
    my $l = `sysctl -n vm.loadavg 2>/dev/null` || `cat /proc/loadavg 2>/dev/null` || '?';
    $l =~ s/[{}\n]//g;
    $l =~ s/^\s+|\s+$//g;
    return $l;
}

package Obj { sub new ($c, $i) { bless { id => $i, name => "object $i", list => [ 1 .. 3 ] }, $c } }

my $shared = { a => 1, b => [ 1, 2, 3 ] };
my %data = (
    'small hashes' => [ map { { id => $_, name => "n$_", ok => !!1, ratio => 0.25 } } 1 .. 1000 ],
    'small arrays' => [ map { [ $_, "s$_", 0.5 ] } 1 .. 1000 ],
    'long strings' => [ ("text \x{263a} " x 100_000), ("\xff\x00" x 500_000) ],
    'small ints'   => [ map { $_ % 200 - 100 } 1 .. 10_000 ],
    'deep nesting' => do { my $d = 1; $d = [$d] for 1 .. 1000; $d },
    'shared refs'  => [ map { [ $shared, $shared ] } 1 .. 1000 ],
    'objects'      => [ map { Obj->new($_) } 1 .. 1000 ],
    'large mixed'  => {
        users => [ map { { id => $_, name => "user $_", email => "u$_\@example.org", score => $_ * 1.5,
                           tags => [qw(red green blue)], active => $_ % 2 ? !!1 : !!0, parent => $shared } } 1 .. 5000 ],
        text  => "\x{e9}t\x{e9} " x 10_000,
        blob  => "\x00\x01\x02" x 10_000,
        nums  => [ 1 .. 10_000 ],
    },
);

my %opts  = (plain => {}, canonical => { canonical => 1 }, validate => {});
# Both check UTF-8 when decoding only with validate_utf8 (the Perl page).
my %dopts = (validate => { validate_utf8 => 1 });
my @cases = ((map { [ $_, 'plain' ] } sort keys %data), [ 'small hashes', 'canonical' ], [ 'large mixed', 'canonical' ],
    [ 'long strings', 'validate' ], [ 'large mixed', 'validate' ]);

# Calls per second of $code: the median of the rounds.
sub rate ($code) {
    my $t0 = time;
    $code->();
    my $n = int($seconds / ((time - $t0) || 1e-6)) || 1;
    my @r;
    for (1 .. $rounds) {
        my $t = time;
        $code->() for 1 .. $n;
        push @r, $n / ((time - $t) || 1e-6);
    }
    @r = sort { $a <=> $b } @r;
    return $r[ $#r / 2 ];
}

say 'Steriol backend: ', Steriol::Encoder->backend, ', ', Steriol::Decoder->backend;
say 'Sereal ', Sereal::Encoder->VERSION, "; $rounds rounds of ${seconds}s, median";
say 'load before: ', load();
printf "%-13s %-9s %-6s %11s %11s %6s %9s %9s\n", qw(case options op sereal/s steriol/s ratio sereal_B steriol_B);
for my $c (@cases) {
    my ($name, $o) = @$c;
    my $d  = $data{$name};
    my $se = Sereal::Encoder->new($opts{$o});
    my $te = Steriol::Encoder->new($opts{$o});
    my $sd = Sereal::Decoder->new($dopts{$o} // {});
    my $td = Steriol::Decoder->new($dopts{$o} // {});
    my ($sdoc, $tdoc) = ($se->encode($d), $te->encode($d));
    for my $op (qw(encode decode)) {
        my ($s, $t) = $op eq 'encode'
            ? (rate(sub { $se->encode($d) }), rate(sub { $te->encode($d) }))
            : (rate(sub { $sd->decode($sdoc) }), rate(sub { $td->decode($tdoc) }));
        printf "%-13s %-9s %-6s %11.1f %11.1f %6.2f %9d %9d\n", $name, $o, $op, $s, $t, $t / $s, length $sdoc, length $tdoc;
    }
}
say 'load after: ', load();
say 'ratio: Steriol / Sereal; above 1 is faster.';
