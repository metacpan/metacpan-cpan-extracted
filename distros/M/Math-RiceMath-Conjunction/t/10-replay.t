package main;
use strict;
use warnings;
use Test2::V0;
use File::Spec;
use FindBin qw($Bin);
use Carp    qw(croak);
use lib "$Bin/lib";
use Replay ();

plan skip_all => 'repository fixture results required'
    if !-e File::Spec->catfile( $Bin, '..', '..', '.git' )
    && !$ENV{RICEMATH_CONJUNCTION_RESULTS};

# Given no result path, When loading records, Then the error names the required variable.
{
    local $ENV{RICEMATH_CONJUNCTION_RESULTS} = undef;
    like(
        dies { Replay::load_records() },
        qr/RICEMATH_CONJUNCTION_RESULTS/xms,
        'unset result path fails explicitly'
    );
}

# Given Rust fixtures, When replayed publicly, Then status, field and every result bit agree.
my ( $rows, $end ) = Replay::load_records();
my $differences = 0;
my %seen;
for my $row ( @{$rows} ) {
    my $difference = Replay::compare_call($row);
    if ( defined $difference ) {
        note $difference if $differences < 10;
        ++$differences;
    }
    $seen{ $row->{precision} . q{:} . $row->{function} } = 1;
}
note scalar @{$rows} . " replayed R lines; $differences differences; END $end";
is( $differences, 0, 'all fixture statuses, fields and bits match Rust' );

# Given the stream, When counted, Then END agrees and every public function has a line.
is( scalar @{$rows}, $end, 'R count equals END' );
my @mapped;
for my $name ( Replay::function_names() ) {
    for my $precision (qw(f64 f32)) {
        ok( $seen{"$precision:$name"}, "$precision $name has a replay line" );
        push @mapped, $name . ( $precision eq 'f32' ? '_f32' : q{} );
    }
}
is( [ sort @mapped ],
    [ sort @Math::RiceMath::Conjunction::EXPORT_OK ],
    'replay catalog covers the complete public API'
);

# Given corrupt streams, When reading, Then fail rather than silently skipping records.
my $first = $rows->[0];
my $line  = join "\t", 'R', $first->{precision}, 0, $first->{case},
    join( q{ }, map { Replay::value_bits( $_, 'f64' ) } @{ $first->{arguments} } ),
    $first->{expected}, $first->{status}, $first->{field};
for my $case (
    [ q{},                     qr/Missing[ ]END/xms ],
    [ "R\n",                   qr/Malformed[ ]R/xms ],
    [ "END 0\nEND 0\n",        qr/after[ ]END/xms ],
    [ "END 0\n$line\n",        qr/after[ ]END/xms ],
    [ "$line\n$line\nEND 2\n", qr/Duplicate[ ]case/xms ],
    [ "$line\n",               qr/Missing[ ]END/xms ],
    [ $line =~ s/\AR\t/R\tf16:/xmsr,        qr/precision/xms ],
    [ $line =~ s/\t0\t/\t999\t/xmsr,        qr/Unknown[ ]function/xms ],
    [ $line =~ s/[0-9a-f]{16}/invalid/xmsr, qr/Malformed[ ]bit/xms ],
    )
{
    my ( $text, $diagnostic ) = @{$case};
    open my $fh, '<', \$text or croak "Cannot open in-memory stream: $!";
    like( dies { Replay::read_records($fh) }, $diagnostic, 'corrupt stream rejected' );
    close $fh or croak "Cannot close in-memory stream: $!";
}

# Given changed expectations, When compared, Then each component detects a difference.
for my $change (
    [ status   => $first->{status} + 1 ],
    [ field    => 'different_field' ],
    [ expected => $first->{expected} . ' different_bits' ]
    )
{
    my ( $key, $value ) = @{$change};
    my %changed = ( %{$first}, $key => $value );
    ok( defined Replay::compare_call( \%changed ), "$key mismatch is detected" );
}

# Given negative zero, When encoded in either precision, Then its sign bit survives.
my $negative_zero = unpack 'd<', pack 'Q<', 1 << 63;
my ($decoded)     = Replay::decode_bits( Replay::value_bits( $negative_zero, 'f64' ) );
is( Replay::value_bits( $decoded, 'f64' ), '8000000000000000', 'f64 signed zero' );
is( Replay::value_bits( $decoded, 'f32' ), '80000000',         'f32 signed zero' );

done_testing;
1;
