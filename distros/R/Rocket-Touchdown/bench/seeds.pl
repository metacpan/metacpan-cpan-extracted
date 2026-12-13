#!/usr/bin/env perl
use 5.014;
use strict;
use warnings;

use Getopt::Long qw/GetOptions/;
use Pod::Usage qw/pod2usage/;
use Time::HiRes qw/clock_gettime CLOCK_PROCESS_CPUTIME_ID/;
use Rocket::Touchdown::Flight;

my %option = (first => 0, count => 200, within => 5, need => 95, show => 20, jobs => 0);
my %set;
GetOptions(\%option, 'first=i', 'count=i', 'seeds=s', 'vehicle=s', '3d', 'all', 'put=s@', 'jobs=i',
    'within=f', 'need=f', 'show=i', 'each', 'time', 'help',
    map { my $name = $_->{name}; ("$name=s" => sub { $set{$name} = $_[1] }) } Rocket::Touchdown::Flight->settings(dimensions => 3))
    or pod2usage(2);
pod2usage(-verbose => 2, -exitval => 0, -noperldoc => 1) if $option{help};

my @seed = $option{seeds} ? map { m/\A(\d+)-(\d+)\z/ ? $1 .. $2 : $_ } split /,/, $option{seeds}
         :                  $option{first} .. $option{first} + $option{count} - 1;
my @put = map {
    m/\A([0-9.]+):([a-z]+)=(\S+)\z/ or die "--put is SECONDS:WHAT=VALUE, and this is $_\n";
    [ int($1 * 32 + 0.5), $2, $3 ];
} @{ $option{put} || [] };
@put = sort { $a->[0] <=> $b->[0] } @put;
my $jobs = $option{jobs} || cores();

# One flight, as a line of what came of it.
my @COLUMN = qw/seed outcome off down side tilt fuel burned planned seconds mean worst hash/;

sub flown {
    my ($seed, %kind) = @_;
    my $flight = Rocket::Touchdown::Flight->new(seed => $seed, %kind, %set);
    my ($took, $worst, $frames) = (0, 0, 0);
    my @ahead = @put;
    until ($flight->over) {
        while (@ahead && $ahead[0][0] <= $flight->frame) { my (undef, @what) = @{ shift @ahead }; $flight->input(@what) }
        my $count = $option{time} ? 1 : @ahead ? $ahead[0][0] - $flight->frame : 1 << 30;
        my $from = clock_gettime(CLOCK_PROCESS_CPUTIME_ID);
        $frames += $flight->frames($count);
        my $ms = 1000 * (clock_gettime(CLOCK_PROCESS_CPUTIME_ID) - $from);
        $took += $ms;
        $worst = $ms if $option{time} && $ms > $worst;
    }
    my $s = $flight->state;
    return join ' ', $seed, $s->{outcome}, map({ sprintf '%.3f', $_ }
        sqrt($s->{offset} ** 2 + $s->{crossoffset} ** 2), -$s->{vz}, sqrt($s->{vx} ** 2 + $s->{vy} ** 2),
        57.29577951 * atan2(sqrt($s->{axis}[0] ** 2 + $s->{axis}[1] ** 2), $s->{axis}[2]),
        $s->{fuel}, $flight->start->{fuel} - $s->{fuel}, $s->{first_fuel}, $flight->time, $took / ($frames || 1), $worst),
        $flight->hash;
}

# All of them, over so many processes.
sub fly {
    my (%kind) = @_;
    my (@read, @row);
    for my $job (0 .. $jobs - 1) {
        pipe my $from, my $to or die "pipe: $!";
        my $pid = fork // die "fork: $!";
        if (!$pid) {
            close $from;
            for my $i (grep { $_ % $jobs == $job } 0 .. $#seed) { print {$to} flown($seed[$i], %kind), "\n" }
            close $to;
            exit 0;
        }
        close $to;
        push @read, $from;
    }
    for my $from (@read) {
        while (my $line = <$from>) {
            my %row;
            @row{@COLUMN} = split ' ', $line;
            push @row, \%row;
        }
    }
    while (wait != -1) { die "a process failed\n" if $? }
    return sort { $a->{seed} <=> $b->{seed} } @row;
}

sub cores {
    my $n = `getconf _NPROCESSORS_ONLN 2>/dev/null` || `sysctl -n hw.ncpu 2>/dev/null` || 1;
    return $n =~ m/(\d+)/ ? $1 : 1;
}

sub spread {
    my ($what, $form, @value) = @_;
    @value = sort { $a <=> $b } @value or return;
    my $sum = 0;
    $sum += $_ for @value;
    printf "  %-22s mean $form  middle $form  95%% $form  worst $form\n", $what, $sum / @value, @value[ @value / 2, 0.95 * $#value, -1 ];
    return;
}

# What came of one kind of flight. Returns whether it was enough.
sub told {
    my (%kind) = @_;
    my @row = fly(%kind);
    my $name = "$kind{vehicle} in " . ($kind{dimensions} == 3 ? 'space' : 'the plane');
    if ($option{each}) {
        print join("\t", 'vehicle', 'dimensions', @COLUMN), "\n" if !$option{headed}++;
        print join("\t", @kind{qw/vehicle dimensions/}, @{$_}{@COLUMN}), "\n" for @row;
    }
    my @landed = grep { $_->{outcome} eq 'landed' } @row;
    my @near = grep { $_->{off} <= $option{within} } @landed;
    my $share = 100 * @near / @row;
    my $good = $share >= $option{need};
    return $good if $option{each};

    my %how;
    $how{ $_->{outcome} }++ for @row;
    printf "%s: %d of %d land, %d within %g m, %.1f%%%s\n", $name, scalar @landed, scalar @row, scalar @near, $option{within}, $share,
        $good ? '' : ", and $option{need}% are wanted";
    print '  ', join(', ', map { "$how{$_} $_" } sort { $how{$b} <=> $how{$a} } keys %how), "\n";
    spread('metres off', '%6.2f', map { $_->{off} } @landed);
    spread('m/s down', '%6.2f', map { $_->{down} } @landed);
    spread('m/s across', '%6.2f', map { $_->{side} } @landed);
    spread('degrees of tilt', '%6.2f', map { $_->{tilt} } @landed);
    spread('burned, over planned', '%6.3f', map { $_->{planned} > 0 ? $_->{burned} / $_->{planned} : 1 } @landed);
    spread('ms a frame', '%6.3f', map { $_->{mean} } @row);
    spread('ms, worst of a flight', '%6.3f', map { $_->{worst} } @row) if $option{time};
    my @bad = grep { $_->{outcome} ne 'landed' || $_->{off} > $option{within} } @row;
    for my $row (@bad[ 0 .. ($#bad < $option{show} ? $#bad : $option{show} - 1) ]) {
        printf "  seed %-6d %-7s %6.1f m off, %5.1f m/s down, %4.1f across, %4.1f degrees, %5.0f kg left    %s\n",
            @{$row}{qw/seed outcome off down side tilt fuel/}, watch($row->{seed}, %kind);
    }
    printf "  and %d more\n", @bad - $option{show} if @bad > $option{show};
    return $good;
}

sub watch {
    my ($seed, %kind) = @_;
    return join ' ', 'touchdown --seed', $seed, ($kind{vehicle} eq 'booster' ? () : "--vehicle $kind{vehicle}"),
        ($kind{dimensions} == 3 ? '--3d' : ()), map { "--$_=$set{$_}" } sort keys %set;
}

my @kind = $option{all}
    ? map { my $vehicle = $_->{name}; map { { vehicle => $vehicle, dimensions => $_ } } 2, 3 } Rocket::Touchdown::vehicles()
    : { vehicle => $option{vehicle} // 'booster', dimensions => $option{'3d'} ? 3 : 2 };
my $short = 0;
$| = 1;
for my $kind (@kind) { told(%{$kind}) or $short++ }
exit($short ? 1 : 0);

__END__

=head1 NAME

seeds.pl - how the seeds come out

=head1 SYNOPSIS

    perl -Mblib bench/seeds.pl
    perl -Mblib bench/seeds.pl --count 1000 --vehicle heavy --3d
    perl -Mblib bench/seeds.pl --seeds 3,17,100-199 --wind 20
    perl -Mblib bench/seeds.pl --put 4:engine=1
    perl -Mblib bench/seeds.pl --all --time
    perl -Mblib bench/seeds.pl --each > seeds.tsv

=head1 DESCRIPTION

Flies the standard start of each seed and says how many land, how many of them within
so many metres of the centre of the pad, how they land, what they burn and how long a
frame takes. Those that do not are listed, with the command to watch each.

=head1 OPTIONS

=over 4

=item --first=N, --count=N

The seeds, from 0 and 200 of them.

=item --seeds=LIST

These instead: numbers and ranges, with commas between.

=item --vehicle=NAME, --3d

What flies, and in space. C<--all> is every type, in the plane and in space.

=item --height=N, --speed=N, --wind=N ...

Any setting of a start, the same for every seed.

=item --put=SECONDS:WHAT=VALUE

Something put in, so long after the start: C<4:engine=1>, C<2.5:kick=-30>. As often as
there are things to put in.

=item --within=M, --need=PERCENT

How near is near, 5, and how many must be, 95. When they are not it exits with 1.

=item --time

Time each frame on its own, which says what the worst took.

=item --each

A line for each flight, with tabs between, and nothing else: the seed, how it came out,
how far off, down, across and tilted, what fuel is left, was burned and was planned, how
long it flew, the mean and the worst frame in ms, and its hash.

=item --show=N

How many of those that do not land near are listed, 20.

=item --jobs=N

How many processes; as many as there are processors unless it is said.

=back

=cut
