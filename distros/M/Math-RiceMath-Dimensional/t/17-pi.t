package main;
use 5.020;
use strict;
use warnings;
use Test2::V0;
use File::Spec;
use FindBin qw($Bin);
use POSIX   qw(isfinite);
use lib "$Bin/../lib", "$Bin/lib";
use Fixture qw(float_failure);
use Carp    qw(croak);
use Math::RiceMath::Dimensional;
use Math::RiceMath::Dimensional::Pi
    qw(default_repeating repeating_by_preference is_repeating_set pi_groups pi_value prototype_value);
my $D      = 'Math::RiceMath::Dimensional::Dimension';
my $R      = 'Math::RiceMath::Dimensional::Rational';
my $E      = 'Math::RiceMath::Dimensional::Error';
my %wanted = map { $_ => 1 }
    qw(default_repeating repeating_by_preference is_repeating_set pi_groups pi_value prototype_value);

# Preserve missing fields in list context so columns keep their positions.
sub read_fixture {
    my ($path) = @_;
    open my $in, '<', $path or croak "Cannot open $path: $!";
    my @lines = grep { !m{\A\#}x } <$in>;
    close $in or croak "Cannot close $path: $!";
    chomp @lines;
    my @columns = split /\t/x, shift @lines;
    my @rows;
    for my $line (@lines) {
        my @fields = split /\t/x, $line, -1;
        croak "Bad row in $path: $line" if @fields != @columns;
        my %row;
        @row{@columns} = map { $_ eq q{-} ? undef : $_ } @fields;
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

sub exact_value {
    my ($row) = @_;
    my @a     = split /,/x, $row->{args};
    my $n     = shift @a;
    my @vars  = map { $D->new( splice @a, 0, 7 ) } 1 .. $n;
    my $name  = $row->{function};
    if ( $name eq 'is_repeating_set' ) {
        shift @a;
        return is_repeating_set( \@vars, \@a ) ? '1' : '0';
    }
    my $len = pop @a;
    my @out = (7) x $len;
    my $k;
    if ( $name eq 'pi_groups' ) {
        shift @a;
        $k = pi_groups( \@vars, \@a, \@out );
        is( [ @out[ $k .. $#out ] ], [ (7) x ( $len - $k ) ], 'group tail unchanged' );
        for my $group ( @out[ 0 .. $k - 1 ] ) {
            is( [ map { $_->to_string } @{$group}[ $n .. 15 ] ],
                [ ('0') x ( 16 - $n ) ],
                'group padding is zero'
            );
            for my $base ( 0 .. 6 ) {
                my $sum = $R->zero;
                for my $j ( 0 .. $n - 1 ) {
                    $sum = $sum->checked_add(
                        $group->[$j]->checked_mul( $R->from_int( $vars[$j]{exponents}[$base] ) ) );
                }
                ok( $sum->is_zero, 'group is dimensionless' );
            }
        }
        return join q{,}, $k, map {
            map { $_->to_string }
                @{$_}[ 0 .. $n - 1 ]
        } @out[ 0 .. $k - 1 ];
    }
    $k
        = $name eq 'default_repeating'
        ? default_repeating( \@vars, \@out )
        : repeating_by_preference( \@vars, \@a, \@out );
    is( [ @out[ $k .. $#out ] ], [ (7) x ( $len - $k ) ], 'output tail stays unchanged' );
    return join q{,}, $k, @out[ 0 .. $k - 1 ];
}

sub float_value {
    my ( $row, $f32 ) = @_;
    my @a     = split /,/x, $row->{args};
    my $n     = shift @a;
    my @group = map { $R->new( $_, 2 ) } splice @a, 0, $n;
    my $cast  = sub { return $f32 ? unpack( 'f', pack( 'f', $_[0] ) ) : 0 + $_[0] };
    my @model = map { $cast->($_) } splice @a, 0, $n;
    my $y;
    if ( $row->{function} eq 'pi_value' ) { $y = pi_value( \@group, \@model ) }
    else {
        my @prototype = map { $cast->($_) } splice @a, 0, $n;
        $y = prototype_value( \@group, \@model, \@prototype, $a[0] );
    }
    $y = $cast->($y);
    ("${E}::NoValue")->throw( reason => 'the result is not finite' ) if !isfinite($y);
    return $y;
}
subtest 'Given fixture rows, when all six functions run, then Rust values and errors match' => sub {
    my %counts;
    for my $file ( glob( File::Spec->catfile( $Bin, 'fixtures', "*.tsv" ) ) ) {
        my $f32 = $file =~ m{_f32\.tsv\z}x;
        for my $row ( grep { $wanted{ $_->{function} } } @{ read_fixture($file) } ) {
            $counts{ $row->{function} }++;
            my $float = exists $row->{o};
            my $y;
            my $error = dies { $y = $float ? float_value( $row, $f32 ) : exact_value($row) };
            my $label = "$row->{function}($row->{args})";
            if ( defined $row->{error} ) {
                ok( error_matches( $row->{error}, $error ), $label );
                next;
            }
            is( $error, undef, "$label succeeds" );
            if ($float) {
                my ( $eps, $tiny ) = $f32 ? ( 2**-23, 2**-126 ) : ( 2**-52, 2**-1022 );
                is( float_failure( $row, $y, $eps, $tiny ), undef, $label );
            }
            else {
                is( "$y", $row->{value}, $label );
                ok( $y eq $row->{x} || index( $y, "$row->{x}," ) == 0, 'independent route X' )
                    if defined $row->{x};
            }
        }
    }
    note join q{, }, map {"$_=$counts{$_}"} sort keys %counts;
    is( [ @counts{ sort keys %wanted } ], [ 44, 24, 159, 30, 30, 23 ], 'all 310 rows replayed' );
};
subtest 'Given Rust edge inputs, when called, then exact groups and similarity hold' => sub {
    my @v   = map { $D->named($_) } qw(AREA LENGTH TIME);
    my @out = (7) x 3;
    is( default_repeating( \@v, \@out ), 2,                    'default rank' );
    is( \@out,                           [ 0, 2, 7 ],          'default pivots and tail' );
    is( repeating_by_preference( \@v, [ 1, 0, 2 ], \@out ), 2, 'preference rank' );
    is( \@out, [ 1, 2, 7 ],                                    'preference pivots and tail' );
    ok( !is_repeating_set( \@v, [ 0, 1 ] ), 'dependent set is false' );
    my @groups = ( 7, 7 );
    is( pi_groups( \@v, [ 0, 2 ], \@groups ), 1, 'one group' );
    is( [ map { $_->to_string } @{ $groups[0] } ],
        [ '-1/2', '1', ('0') x 14 ],
        'half exponent and zero padding'
    );
    is( $groups[1],                                                     7, 'group tail untouched' );
    is( pi_value( [ map { $R->zero } 1 .. 4 ], [ 1.25, 2.5, 4, 0.5 ] ), 1, 'zero exponents' );
    my @g      = map { $R->from_int($_) } ( 1, 1, 1, -1 );
    my @model  = ( 1.25, 2.5, 4, 0.5 );
    my $target = pi_value( \@g, \@model );

    for my $unknown ( 0 .. 3 ) {
        my @p = (2) x 4;
        $p[$unknown] = prototype_value( \@g, \@model, \@p, $unknown );
        ok( abs( pi_value( \@g, \@p ) - $target ) <= 64 * 2**-52 * $target,
            'prototype preserves group' );
    }
    for my $exponent (
        $R->new( 1, 3 ),
        $R->from_int('-9223372036854775808'),
        $R->from_int('9223372036854775807')
        )
    {
        ok( error_matches( 'InvalidInput:group', dies { pi_value( [$exponent], ['nan'] ) } ),
            'group validation first' );
    }
    ok( error_matches( 'InvalidInput:values', dies { pi_value( [ $R->one ], [] ) } ),
        'value length' );
    ok( error_matches( 'InvalidInput:model', dies { prototype_value( [ $R->one ], [], [], 2 ) } ),
        'model first' );
    ok( error_matches(
            'InvalidInput:prototype',
            dies { prototype_value( [ $R->one ], [1], [], 2 ) }
        ),
        'prototype before unknown'
    );
};
done_testing;
1;
