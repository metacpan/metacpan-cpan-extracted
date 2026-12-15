package Math::RiceMath::UnitsGlue::Signature;
use strict;
use warnings;
use Carp           qw(croak);
use File::Basename qw(dirname);
use File::Spec;
use Math::RiceMath::UnitsGlue::Error;
use Math::RiceMath::UnitsGlue::Dimension;
use Math::RiceMath::UnitsGlue::Rational;
use Math::RiceMath::UnitsGlue::Unit;
use Math::RiceMath::UnitsGlue::Table;
use Math::RiceMath::UnitsGlue::Algebra;
my $ERR  = 'Math::RiceMath::UnitsGlue::Error';
my $RAT  = 'Math::RiceMath::UnitsGlue::Rational';
my $UNIT = 'Math::RiceMath::UnitsGlue::Unit';
my $DIM  = 'Math::RiceMath::UnitsGlue::Dimension';

my $TABLE = File::Spec->catfile( dirname(__FILE__), 'data', 'signatures.rs' );
my @ROWS;
my $RAW      = qr{Rational::raw\(([-\d_]+),\s([\d_]+)\)}xms;
my $KRATE    = qr{Argument\s\{\skrate:\s"([^"]+)",}xms;
my $FUNCTION = qr{\sfunction:\s"([^"]+)",\svariant:\s"([^"]+)",}xms;
my $HEAD     = qr{$KRATE$FUNCTION}xms;
my $NAME     = qr{\srole:\sRole::(\w+),\sname:\s"([^"]+)",}xms;
my $EXPR     = qr{\sstated:\s"([^"]*)",\sexpression:\s"([^"]*)",}xms;
my $MID      = qr{$NAME$EXPR}xms;
my $DIMS     = qr{\sunit:\sUnit::from_parts\(Dimension::new\(([^)]*)\),}xms;
my $BODY     = qr{$DIMS\s$RAW,\s(-?\d+),\s$RAW,}xms;
my $BITS     = qr{\sf64::from_bits\(0x([0-9a-f_]+)\)}xms;
my $ROW      = qr{$HEAD$MID$BODY$BITS}xms;

sub _row {
    my ($fields) = @_;
    my ($krate, $function, $variant, $role, $name, $stated, $expr,
        $dims,  $n,        $d,       $pi,   $on,   $od,     $hex
    ) = @{$fields};
    tr/_//d for $hex, $n, $d, $on, $od;
    my $unit = $UNIT->from_parts(
        $DIM->new( split /,\s*/xms, $dims ),
        $RAT->new( $n,              $d ),
        $pi,
        $RAT->new( $on, $od ),
        unpack( 'd>', pack( 'H16', $hex ) )
    );
    return Math::RiceMath::UnitsGlue::Argument->new(
        krate      => $krate,
        function   => $function,
        variant    => $variant,
        role       => Math::RiceMath::UnitsGlue::Role->new($role),
        name       => $name,
        stated     => $stated,
        expression => $expr,
        unit       => $unit
    );
}

sub load_table {
    my ($path) = @_;
    open my $fh, '<', $path or croak "signature table $path: $!";
    my @lines = <$fh>;
    close $fh or croak "signature table close: $!";
    @ROWS = map { _row($_) } grep { scalar @{$_} } map { [ $_ =~ $ROW ] } @lines;
    return scalar @ROWS;
}
sub table { load_table($TABLE) if !@ROWS; return \@ROWS; }

sub _invalid {
    my ($name) = @_;
    return
        "${ERR}::InvalidInput"->new( name => $name, reason => 'not in the signature table' )->throw;
}

sub arguments {
    my ( $krate, $function, $variant ) = @_;
    my @k = grep { $_->krate eq $krate } @{ table() };
    _invalid('krate') if !@k;
    my @f = grep { $_->function eq $function } @k;
    _invalid('function') if !@f;
    my @v = grep { $_->variant eq $variant } @f;
    _invalid('variant') if !@v;
    return \@v;
}

sub find_argument {
    my ( $krate, $function, $variant, $name ) = @_;
    my ($row) = grep { $_->name eq $name } @{ arguments( $krate, $function, $variant ) };
    return $row // _invalid('name');
}

sub check_argument {
    my ( $argument, $unit ) = @_;
    return Math::RiceMath::UnitsGlue::Algebra::conversion( $unit, $argument->unit );
}
1;
__END__

=head1 NAME

Math::RiceMath::UnitsGlue::Signature - the units that other specs state for function arguments

=head1 SYNOPSIS

    my $rows = Math::RiceMath::UnitsGlue::Signature::arguments('ricemath-psychro', 'calc_from_rel_hum', 'si');

=head1 DESCRIPTION

A port of the Rust module C<signature>. C<arguments> returns the rows of a
run or throws C<InvalidInput> (C<krate>, C<function>, C<variant>).
C<find_argument> returns the first row of that name or throws C<InvalidInput>
(C<name>). C<check_argument> returns the C<Conversion> to the stated unit.
C<table()> reads the bundled C<data/signatures.rs>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0.

=cut
