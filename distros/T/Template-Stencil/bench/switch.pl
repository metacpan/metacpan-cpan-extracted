#!perl
# Benchmark {% switch %} against the equivalent {% if %}/{% elsif %} chain
# and against hand-written perl, per kind of case and per number of arms.
#
#   perl -Mblib bench/switch.pl [rounds] [filter-regex]
#
# Timing on a shared machine is noisy in one direction only (things get
# slower, never faster), so every variant of a workload runs once per round,
# interleaved - drift hits all of them alike - and the best round is kept.
# "ns" is one render; "+ns" is that minus an empty render of the same
# shape, i.e. the cost of the decision itself. bench/ is not part of
# make test.
#
# Every template is rendered from a FILE, by name. A template handed in as a
# source string is looked up by hashing its whole source on every render
# (~2 ns a byte), which would charge a big switch for its size rather than
# for its work.

use 5.010;
use strict;
use warnings;
use Time::HiRes ();
use File::Temp ();
use FindBin;
use lib "$FindBin::Bin/../blib/lib", "$FindBin::Bin/../blib/arch";
use Template::Stencil;

my $rounds = shift(@ARGV) || 15;
my $only   = shift(@ARGV);

my $dir = File::Temp::tempdir(CLEANUP => 1);
my $s   = Template::Stencil->new(template_dir => $dir, stat_ttl => -1,
                                 filters => { is_big => sub { $_[0] > 100 } });
my $seq = 0;

# ns per render, best of $rounds, all variants interleaved per round
sub race {
    my (%variants) = @_;
    my %best;
    my @names = sort keys %variants;
    for my $name (@names) {                        # warm, and size the batch
        my $code = $variants{$name};
        $code->() for 1 .. 200;
    }
    my $batch = 2000;
    for (1 .. $rounds) {
        for my $name (@names) {
            my $code = $variants{$name};
            my $t0 = Time::HiRes::time();
            $code->() for 1 .. $batch;
            my $ns = (Time::HiRes::time() - $t0) / $batch * 1e9;
            $best{$name} = $ns if !defined $best{$name} || $ns < $best{$name};
        }
    }
    return \%best;
}

# write the template to a file and return a closure rendering it by name
sub file_template {
    my ($t, $d) = @_;
    my $name = 't' . $seq++;
    open my $fh, '>', "$dir/$name.tmpl" or die $!;
    binmode $fh;
    print $fh $t;
    close $fh;
    return sub { Template::Stencil::render($s, $name, $d) };
}

# A workload: switch, the same as an if/elsif chain, the same in perl, and
# an empty render of the same data to subtract.
sub workload {
    my (%w) = @_;
    return if $only && $w{name} !~ /$only/;
    my %variants = (
        'switch'   => file_template($w{switch}, $w{data}),
        'if/elsif' => file_template($w{ifchain}, $w{data}),
        'empty'    => file_template('{% t %}', $w{data}),
        ($w{perl} ? ('perl' => $w{perl}) : ()),
    );
    # all variants must agree before they are timed
    my $want = $variants{switch}->();
    my $got  = $variants{'if/elsif'}->();
    die "$w{name}: switch '$want' vs if/elsif '$got'\n" unless $want eq $got;
    if ($w{perl}) {
        my $p = $w{perl}->();
        die "$w{name}: switch '$want' vs perl '$p'\n" unless $want eq $p;
    }
    my $best = race(%variants);
    my $empty = $best->{empty};
    printf "%-38s switch %6.0f ns (+%5.0f)   if/elsif %6.0f ns (+%5.0f)   %5.2fx%s\n",
        $w{name}, $best->{switch}, $best->{switch} - $empty, $best->{'if/elsif'}, $best->{'if/elsif'} - $empty,
        ($best->{'if/elsif'} - $empty) / (($best->{switch} - $empty) || 1),
        $w{perl} ? sprintf('   perl %5.0f ns', $best->{perl}) : '';
}

# ---- string arms ---------------------------------------------------------------

for my $n (5, 20, 80) {
    my @k = map { "key$_" } 1 .. $n;
    my $sw = '{% switch t %}' . join('', map { "{% case \"$k[$_]\" %}$_" } 0 .. $#k)
           . '{% default %}-{% end %}';
    my $if = "{% if t eq \"$k[0]\" %}0"
           . join('', map { "{% elsif t eq \"$k[$_]\" %}$_" } 1 .. $#k)
           . '{% else %}-{% end %}';
    for my $hit ([ 'first', $k[0] ], [ 'last', $k[-1] ], [ 'miss', 'nope' ]) {
        my %d = (t => $hit->[1]);
        workload(name => "string, $n arms, $hit->[0]", switch => $sw, ifchain => $if,
                 data => \%d,
                 perl => sub { my $t = $d{t}; my $i = 0;
                               for (@k) { return $i if $t eq $_; $i++ } '-' });
    }
}

# ---- numeric arms: an integer topic, and a numeric string topic ------------------

for my $n (5, 20) {
    my $sw = '{% switch t %}' . join('', map { "{% case $_ %}$_" } 1 .. $n)
           . '{% default %}-{% end %}';
    my $if = "{% if t == 1 %}1" . join('', map { "{% elsif t == $_ %}$_" } 2 .. $n)
           . '{% else %}-{% end %}';
    workload(name => "numeric, $n arms, last, IV topic", switch => $sw, ifchain => $if,
             data => { t => $n });
    workload(name => "numeric, $n arms, last, string topic", switch => $sw, ifchain => $if,
             data => { t => "$n" });
}

# ---- ranges, lists --------------------------------------------------------------

workload(name => 'ranges, 10 arms, last',
         switch => '{% switch t %}' . join('', map { "{% case [" . ($_ * 100) . " .. "
                   . ($_ * 100 + 99) . "] %}$_" } 0 .. 9) . '{% end %}',
         ifchain => '{% if t >= 0 && t <= 99 %}0' . join('', map { "{% elsif t >= " . ($_ * 100)
                   . " && t <= " . ($_ * 100 + 99) . " %}$_" } 1 .. 9) . '{% end %}',
         data => { t => 950 });
workload(name => 'list of 10 strings, last',
         switch => '{% switch t %}{% case [' . join(', ', map { "\"s$_\"" } 1 .. 10)
                   . '] %}in{% default %}out{% end %}',
         ifchain => '{% if ' . join(' || ', map { "t eq \"s$_\"" } 1 .. 10)
                   . ' %}in{% else %}out{% end %}',
         data => { t => 's10' });

# ---- regex (the if/elsif chain has no regex: a literal eq stands in) --------------

workload(name => 'regex anchored, short subject',
         switch => '{% switch t %}{% case /^GET$/ %}g{% default %}-{% end %}',
         ifchain => '{% if t eq "GET" %}g{% else %}-{% end %}',
         data => { t => 'GET' },
         perl => do { my $d = 'GET'; sub { $d =~ /^GET$/ ? 'g' : '-' } });
for my $len (100, 10_000) {
    my $subject = ('x' x $len) . 'needle';
    workload(name => "regex unanchored, ${len}-char subject",
             switch => '{% switch t %}{% case /needle/ %}y{% default %}n{% end %}',
             ifchain => '{% if t %}y{% else %}n{% end %}',
             data => { t => $subject },
             perl => sub { $subject =~ /needle/ ? 'y' : 'n' });
}
workload(name => 'regex with classes, 40-char subject',
         switch => '{% switch t %}{% case /^[a-z0-9._-]+@[a-z0-9-]+\.[a-z]{2,}$/i %}email'
                   . '{% default %}-{% end %}',
         ifchain => '{% if t %}email{% else %}-{% end %}',
         data => { t => 'someone.name@example-domain.org' });

# ---- =~ path: a data pattern, compiled per evaluation ----------------------------

workload(name => '=~ path, qr// of 20 chars',
         switch => '{% switch t %}{% case =~ p %}y{% default %}n{% end %}',
         ifchain => '{% if t %}y{% else %}n{% end %}',
         data => { t => 'abc-123-xyz', p => qr/^[a-z]+-\d+-[a-z]+$/ });

# ---- predicate: a perl call ----------------------------------------------------------

workload(name => 'predicate \\&is_big',
         switch => '{% switch t %}{% case \\&is_big %}big{% default %}small{% end %}',
         ifchain => '{% if t > 100 %}big{% else %}small{% end %}',
         data => { t => 150 });
