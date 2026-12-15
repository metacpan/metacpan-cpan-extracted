package main;
use 5.020;
use strict;
use warnings;
use Test2::V0;
use File::Spec;
use Carp    qw(croak);
use FindBin qw($Bin);
use POSIX   qw(isfinite);
use lib "$Bin/../lib", "$Bin/lib";
use Fixture qw(float_failure);
use Math::RiceMath::Dimensional;
use Math::RiceMath::Dimensional::Heat
    qw(prandtl nusselt biot peclet stanton fourier jakob stefan graetz boiling);
use Math::RiceMath::Dimensional::Mass
    qw(schmidt sherwood lewis mass_peclet damkohler thiele_modulus mass_stanton mass_biot);
my $E    = 'Math::RiceMath::Dimensional::Error';
my @heat = qw(prandtl nusselt biot peclet stanton fourier jakob stefan graetz boiling);
my @mass = qw(schmidt sherwood lewis mass_peclet damkohler thiele_modulus mass_stanton mass_biot);
my %fn;
$fn{$_} = Math::RiceMath::Dimensional::Heat->can($_) for @heat;
$fn{$_} = Math::RiceMath::Dimensional::Mass->can($_) for @mass;

sub read_rows {
    my ($path) = @_;
    open my $in, '<', $path or croak "Cannot open $path: $!";
    my @line = <$in>;
    close $in or croak "Cannot close $path: $!";
    chomp @line;
    @line = grep { $_ !~ m{\A\#}x } @line;
    my @column = split /\t/x, shift @line, -1;
    my @rows;

    for my $line (@line) {
        my @field = split /\t/x, $line, -1;
        croak "Bad row in $path: $line" if @field != @column;
        my %row;
        @row{@column} = map { $_ eq q{-} ? undef : $_ } @field;
        push @rows, \%row;
    }
    return \@rows;
}

sub error_matches {
    my ( $want, $got ) = @_;
    return ref $got && $got->isa("${E}::NoValue") if $want eq 'NoValue';
    my ($name) = $want =~ m{\AInvalidInput:(.*)\z}x;
    return ref $got && $got->isa("${E}::InvalidInput") && $got->name eq $name;
}

sub replay {
    my ( $path, $f32, $expected ) = @_;
    my ( $count, %previous );
    my @failure;
    my ( $eps, $tiny ) = $f32 ? ( 2**-23, 2**-126 ) : ( 2**-52, 2**-1022 );
    for my $row ( grep { exists $fn{ $_->{function} } } @{ read_rows($path) } ) {
        $count++;
        my $name = $row->{function};
        my @arg  = map { 0 + $_ } split /,/x, $row->{args};
        @arg = map { unpack 'f', pack 'f', $_ } @arg if $f32;
        my $y;
        my $got = dies {
            $y = $fn{$name}->(@arg);
            if ($f32) {
                $y = unpack 'f', pack 'f', $y;
                ( $E . '::NoValue' )->throw( reason => 'the result is not finite' )
                    if !isfinite($y);
            }
        };
        my $label = "$path $name($row->{args})";
        if ( defined $row->{error} ) {
            push @failure, "$label: wrong error" if !error_matches( $row->{error}, $got );
            next;
        }
        my $why = defined $got ? "threw $got" : float_failure( $row, $y, $eps, $tiny );
        push @failure, "$label: $why" if defined $why;
        if ( defined $row->{mono} && $row->{mono} eq 'up' && !defined $got ) {
            my $key = "$name/$row->{group}";
            push @failure, "$label: route P" if exists $previous{$key} && $y <= $previous{$key};
            $previous{$key} = $y;
        }
    }
    is( $count,    $expected, "$path replay count" );
    is( \@failure, [],        "$path values and error classes" );
    return $count;
}
subtest 'Given fixture rows, when replayed, then values and errors match Rust' => sub {
    my $count = 0;
    for my $f32 ( 0, 1 ) {
        my $suffix = $f32 ? '_f32' : q{};
        $count += replay( File::Spec->catfile( $Bin, 'fixtures', "values$suffix.tsv" ), $f32, 251 );
        $count += replay( File::Spec->catfile( $Bin, 'fixtures', "heat2$suffix.tsv" ),  $f32, 37 );
        $count += replay( File::Spec->catfile( $Bin, 'fixtures', "mass2$suffix.tsv" ),  $f32, 39 );
    }
    is( $count, 654, 'all 654 heat and mass fixture rows replayed' );
    my @exact = grep { exists $fn{ $_->{function} } }
        @{ read_rows( File::Spec->catfile( $Bin, 'fixtures', "exact.tsv" ) ) };
    is( \@exact, [], 'no exact rows for these floating functions' );
};
subtest 'Given Rust edge inputs, when called, then each function matches' => sub {
    for my $case (
        qw(
        nusselt:0-1-1 biot:0-1-1 peclet:0-1-1 stanton:0-1-1-1 boiling:0-1-1
        sherwood:0-1-1 mass_peclet:0-1-1 damkohler:0-1-1 mass_stanton:0-1 mass_biot:0-1-1
        thiele_modulus:0-1-1 jakob:1-0-1 stefan:1-0-1
        )
        )
    {
        my ( $name, $args ) = split /:/x, $case;
        is( $fn{$name}->( split /-/x, $args ), 0, "$name zero" );
    }
    is( $fn{fourier}->( 1, 4, 2 ), 1, 'fourier length squared' );
    for my $case (
        [ prandtl => [ 0, 1, 1 ],    'cp' ],
        [ schmidt => [ 1, 'Inf' ],   'd' ],
        [ lewis   => [ 1, 0 ],       'd' ],
        [ graetz  => [ 1, 1, 0, 1 ], 'x' ],
        )
    {
        my $got = dies { $fn{ $case->[0] }->( @{ $case->[1] } ) };
        ok( error_matches( "InvalidInput:$case->[2]", $got ), "$case->[0] invalid input" );
    }
};
done_testing;
1;
