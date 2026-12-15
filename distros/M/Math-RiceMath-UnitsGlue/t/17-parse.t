package main;
use strict;
use warnings;
use Test2::V0;
use FindBin qw($Bin);
use File::Spec;
use lib "$Bin/lib";
use Fixture                   qw(read_rows float_checks exact_checks code);
use Math::RiceMath::UnitsGlue qw(Error Unit find_unit
    product power parse_unit convert_text arguments find_argument check_argument);

sub unit_of {
    my ($spec) = @_;
    return Unit()->ONE      if $spec eq '1';
    return find_unit($spec) if $spec !~ m/[ ^|]/xms;
    my $out = Unit()->ONE;
    for my $item ( split /[ ]/xms, $spec ) {
        $item =~ s/\|//gxms;
        my ( $symbol, $k ) = split /\^/xms, $item;
        $out = product( $out, power( find_unit($symbol), $k // 1 ) );
    }
    return $out;
}

sub unit_text {
    my ($u) = @_;
    return join q{;}, join( q{,}, @{ $u->dimension->{exponents} } ), $u->factor->to_string, $u->pi,
        $u->offset->to_string;
}

sub fails {
    my ( $run, $code, $name ) = @_;
    my $ok  = eval { $run->(); 1 };
    my $err = $@;
    ok( !$ok, "$name throws" );
    is( ref($err) && $err->isa( Error() ) ? code($err) : "$err", $code, "$name error class" );
    return;
}

sub run_exact {
    my ($row) = @_;
    my ( $name, $args ) = ( $row->{function}, $row->{args} );
    return unit_text( parse_unit($args) ) if $name eq 'parse_unit';
    if ( $name eq 'arguments' ) {
        my $rows = arguments( split /,/xms, $args );
        return @{$rows} . q{|} . join q{,}, map { $_->name . q{:} . lc $_->role->name } @{$rows};
    }
    if ( $name eq 'find_argument' ) {
        my $a = find_argument( split /,/xms, $args );
        return join q{|}, lc $a->role->name, $a->stated, $a->expression, unit_text( $a->unit );
    }
    my ( $krate, $function, $variant, $arg, $spec ) = split /,/xms, $args, 5;
    my $c = check_argument( find_argument( $krate, $function, $variant, $arg ), unit_of($spec) );
    return join q{;}, $c->ratio->to_string, $c->pi, $c->zero->to_string;
}
my %counts;
for my $row (
    grep { $_->{function} =~ m/\A(?:parse_unit|arguments|find_argument|check_argument)\z/xms }
    @{ read_rows( File::Spec->catfile( $Bin, 'fixtures', 'exact.tsv' ) ) } )
{
    $counts{ $row->{function} }++;
    my $label = "$row->{function} $row->{args}";
    if ( defined $row->{error} ) {
        fails( sub { run_exact($row) }, $row->{error}, $label );
        next;
    }
    my $text = eval { run_exact($row) };
    ok( defined $text && exact_checks( $row, $text ), "exact $label" );
}
for my $file (qw(values.tsv values_f32.tsv)) {
    my $f32  = $file eq 'values_f32.tsv';
    my $rows = read_rows( File::Spec->catfile( $Bin, 'fixtures', $file ) );
    for my $row ( grep { $_->{function} eq 'convert_text' } @{$rows} ) {
        $counts{$file}++;
        my ( $from, $to ) = split /,/xms, $row->{units}, 2;
        my $label = "$file convert_text $row->{value} $row->{units}";
        my $run   = sub { convert_text( $row->{value}, $from, $to, $f32 ? 'f32' : 'f64' ) };
        if ( defined $row->{error} ) { fails( $run, $row->{error}, $label ); next; }
        my $y = eval { $run->() };
        ok( defined $y && float_checks( $row, $y, $f32 ), $label );
    }
}
my $first = Math::RiceMath::UnitsGlue::Signature::table()->[0];
my $map   = check_argument( $first, $first->unit );
is( $map->ratio->to_string, '1/1', 'check_argument identity ratio' );
fails( sub { convert_text( 1e39, 'zz', 'qq', 'f32' ) },
    'InvalidInput:value', 'convert_text validates the rounded f32 value before parsing' );
is( unit_text( parse_unit('m/s*s') ),
    unit_text( parse_unit('(m/s)*s') ),
    'operators go left to right'
);

for my $missing ( q{}, 'not_in_signature_table', q{ }, "\x{3bb}" ) {
    fails( sub { arguments( $missing, $missing, $missing ) },
        'InvalidInput:krate', 'arguments crate first' );
    fails( sub { arguments( $first->krate, $missing, $missing ) },
        'InvalidInput:function', 'arguments function next' );
    fails( sub { find_argument( $first->krate, $first->function, $missing, $missing ) },
        'InvalidInput:variant', 'find_argument variant before name' );
    fails( sub { find_argument( $first->krate, $first->function, $first->variant, $missing ) },
        'InvalidInput:name', 'find_argument missing name' );
}
fails( sub { check_argument( $first, parse_unit('A') ) },
    'DimensionMismatch', 'check_argument wrong dimension' );
is( \%counts,
    {   parse_unit       => 112,
        arguments        => 33,
        find_argument    => 89,
        check_argument   => 33,
        'values.tsv'     => 28,
        'values_f32.tsv' => 28
    },
    'all 323 fixture rows replayed'
);
done_testing;
1;
