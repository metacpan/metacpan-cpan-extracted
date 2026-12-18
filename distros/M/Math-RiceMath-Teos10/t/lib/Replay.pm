package Replay;

use 5.020;
use strict;
use warnings;
use Carp                   qw(croak);
use Math::RiceMath::Teos10 ();

# Helpers for the fixture replay: read the results file, convert bits, call the public subs.

# Positions (zero-based) of the integer arguments of the functions that take derivative orders.
my %INTEGER_ARGS = (
    gibbs     => [ 0, 1, 2 ],
    gibbs_ice => [ 0, 1 ],
);

sub integer_positions {
    my ($name) = @_;
    return @{ $INTEGER_ARGS{$name} // [] };
}

sub bits_of_double {
    my ($value) = @_;
    return sprintf '%016x', unpack 'Q<', pack 'd<', $value;
}

sub double_of_bits {
    my ($hex) = @_;
    croak "invalid f64 bits '$hex'" if $hex !~ /\A[0-9a-f]{16}\z/xms;
    return unpack 'd>', pack 'H16', $hex;
}

# Parse the file into { rows => [ [precision, name, row, args, code, results, field] ], end => N }.
sub read_results {
    my ($path) = @_;
    open my $fh, '<', $path or croak "cannot read $path: $!";
    my @lines = <$fh>;
    close $fh or croak "cannot close $path: $!";
    my ( @rows, $end );
    my $number = 0;
    for my $line (@lines) {
        $number++;
        chomp $line;
        next if $line eq q{};
        if ( $line =~ /\AEND\ (\d+)\z/xms ) {
            croak 'duplicate END line' if defined $end;
            $end = $1;
            next;
        }
        croak 'row after END line' if defined $end;
        my @part = split /\t/xms, $line, -1;
        croak "bad column count in line $number: " . scalar @part
            if @part != 8 || $part[0] ne 'R';
        push @rows, [ @part[ 1 .. 7 ] ];
    }
    return { rows => \@rows, end => $end };
}

# Run one row through the public sub; return [ status, [result bits], field ].
sub replay_row {
    my ( $precision, $name, $args_hex ) = @_;
    my $sub = Math::RiceMath::Teos10->can( $name . ( $precision eq 'f32' ? '_f32' : q{} ) )
        or croak "no public sub for $precision $name";
    my @args = map { double_of_bits($_) } split /,/xms, $args_hex;
    $args[$_] = int $args[$_] for integer_positions($name);
    my $result = eval { $sub->(@args) };
    if ( my $error = $@ ) {
        croak $error if !ref $error || !$error->can('status');
        return [ $error->status, [], $error->field // q{} ];
    }
    my @values = ref $result ? @{$result} : ($result);
    return [ 0, [ map { bits_of_double($_) } @values ], q{} ];
}

# Sorted names of the functions that have a replay line at either precision.
sub function_names {
    my ($rows) = @_;
    my %name   = map { $_->[1] => 1 } @{$rows};
    my @sorted = sort keys %name;
    return @sorted;
}

1;

__END__

=head1 NAME

Replay - helpers for the fixture replay test 10-replay.t

=cut
