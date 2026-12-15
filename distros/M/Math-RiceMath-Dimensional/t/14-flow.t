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
use Math::RiceMath::Dimensional::Flow qw(reynolds reynolds_kinematic mach froude euler);
use Math::RiceMath::Dimensional::Forces
    qw(strouhal knudsen weber capillary bond archimedes galilei morton ohnesorge dean rossby ekman cauchy stokes_number hartmann);
my $E = 'Math::RiceMath::Dimensional::Error';
my %fn;
$fn{$_} = Math::RiceMath::Dimensional::Flow->can($_)
    for qw(reynolds reynolds_kinematic mach froude euler);
$fn{$_} = Math::RiceMath::Dimensional::Forces->can($_)
    for
    qw(strouhal knudsen weber capillary bond archimedes galilei morton ohnesorge dean rossby ekman cauchy stokes_number hartmann);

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
        $count += replay( File::Spec->catfile( $Bin, 'fixtures', "values$suffix.tsv" ), $f32, 270 );
        $count += replay( File::Spec->catfile( $Bin, 'fixtures', "forces2$suffix.tsv" ), $f32, 40 );
        $count += replay( File::Spec->catfile( $Bin, 'fixtures', "forces3$suffix.tsv" ), $f32, 40 );
    }
    is( $count, 700, 'all 700 flow and forces fixture rows replayed' );
    my @exact = grep { exists $fn{ $_->{function} } }
        @{ read_rows( File::Spec->catfile( $Bin, 'fixtures', "exact.tsv" ) ) };
    is( \@exact, [], 'no exact rows for these floating functions' );
};
subtest 'Given Rust edge inputs, when called, then each function matches' => sub {
    for my $case (
        qw(
        reynolds:1-0-1-1 mach:0-340 euler:0-1-2 strouhal:0-1-2 weber:1-0-2-3
        capillary:1-0-2 bond:0-1-2-3 archimedes:1-0-1-1-1 morton:1-0-1-1-1
        ohnesorge:0-1-1-1 dean:1-0-1-1-1 rossby:0-1-1 ekman:0-1-1 cauchy:1-0-1
        stokes_number:0-1-1 hartmann:0-1-1-1
        )
        )
    {
        my ( $name, $args ) = split /:/x, $case;
        is( $fn{$name}->( split /-/x, $args ), 0, "$name zero" );
    }
    is( $fn{galilei}->( 1, 4, 1 ), 64, 'galilei length cubed' );
    for my $case (
        [ reynolds_kinematic => [ 1, 1, 'Inf' ], 'nu' ],
        [ froude             => [ 1, 1, 'NaN' ], 'l' ],
        [ knudsen            => [ 0, 1 ], 'lambda' ]
        )
    {
        my $got = dies { $fn{ $case->[0] }->( @{ $case->[1] } ) };
        ok( error_matches( "InvalidInput:$case->[2]", $got ), "$case->[0] invalid input" );
    }
};
done_testing;
1;
