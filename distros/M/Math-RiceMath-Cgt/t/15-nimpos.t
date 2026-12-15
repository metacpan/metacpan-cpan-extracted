#!/usr/bin/env perl

use strict;
use warnings;

use Carp    qw(croak);
use English qw(-no_match_vars);
use File::Spec;
use FindBin qw($Bin);
use lib File::Spec->catdir( $Bin, 'lib' );

require Test2::V0;
Test2::V0->import;
require Math::RiceMath::Cgt;
my @NAMES = qw(
    nim_winning_move misere_nim_is_p_position moore_nim_is_p_position
    staircase_nim_winning_move lasker_nim_grundy lasker_nim_is_p_position
    octal_grundy octal_period hex_grundy
);
Math::RiceMath::Cgt->import(@NAMES);

my %want = map { $_ => 1 } @NAMES;
my ( %counts, %errors );

sub fixture_rows {
    my ($path) = @_;
    open my $fh, q{<}, $path or croak "Cannot open $path: $OS_ERROR";
    my @lines = <$fh>;
    close $fh or croak "Cannot close $path: $OS_ERROR";
    my @columns = qw(function case args error o x);
    my @rows;
    for my $line (@lines) {
        next if $line =~ m{\A \#}xms;
        chomp $line;
        my @fields = split /\t/xms, $line, -1;
        next                             if $fields[0] eq 'function';
        croak "Bad fixture row in $path" if @fields != @columns;
        my %row;
        @row{@columns} = @fields;
        push @rows, \%row;
    }
    return \@rows;
}

sub list_of {
    my ($text) = @_;
    return [ $text eq 'empty' ? () : split /,/xms, $text ];
}

sub move_text {
    my ($move) = @_;
    return defined $move ? join q{;}, @{$move} : 'none';
}

sub bool_text {
    my ($value) = @_;
    return $value ? 'true' : 'false';
}

# Each runner takes the argument fields and returns the text of the result.
my %run = (
    nim_winning_move           => sub { move_text( nim_winning_move( list_of( $_[0] ) ) ) },
    staircase_nim_winning_move =>
        sub { move_text( staircase_nim_winning_move( list_of( $_[0] ) ) ) },
    misere_nim_is_p_position => sub { bool_text( misere_nim_is_p_position( list_of( $_[0] ) ) ) },
    lasker_nim_is_p_position => sub { bool_text( lasker_nim_is_p_position( list_of( $_[0] ) ) ) },
    moore_nim_is_p_position  =>
        sub { bool_text( moore_nim_is_p_position( list_of( $_[0] ), $_[1] ) ) },
    lasker_nim_grundy => sub { lasker_nim_grundy( $_[0] ) . q{} },
    octal_grundy      => sub { fill( \&octal_grundy, @_ ) },
    hex_grundy        => sub { fill( \&hex_grundy,   @_ ) },
    octal_period      => sub {
        my @out = (0) x $_[1];
        my ($p) = octal_period( $_[0], \@out );
        return $p ? join q{;}, @{$p} : 'none';
    },
);

sub fill {
    my ( $code, $text, $len ) = @_;
    my @out = (0) x $len;
    $code->( $text, \@out );
    return @out ? join q{,}, @out : 'empty';
}

# Given the generated rows, when replayed, then each result is exact or the typed error agrees.
my @files = ( 'exact.tsv', 'nim_variants.tsv', 'hex_games.tsv' );
for my $file (@files) {
    for my $row ( @{ fixture_rows( File::Spec->catfile( $Bin, 'fixtures', $file ) ) } ) {
        my $f = $row->{function};
        next if !$want{$f};
        $counts{$f}++;
        my $label = "$f $row->{case}";
        my $got   = eval { $run{$f}->( split /;/xms, $row->{args} ) };
        my $err   = $@;
        if ( $row->{error} ne q{-} ) {
            my ( $kind, $name ) = split /:/xms, $row->{error};
            isa_ok( $err, ["Math::RiceMath::Cgt::Error::$kind"], $label );
            is( $err->name, $name, "$label argument" ) if defined $name && ref $err;
            $errors{$f}++;
            next;
        }
        is( $err,   q{},       "$label succeeds" );
        is( "$got", $row->{o}, "$label route O" );
    }
}
my $total = 0;
$total += $_ for values %counts;
is( [ sort keys %counts ], [ sort @NAMES ], 'every function has fixture rows' );
is( $total,                450,             'all fixture rows replayed' );
ok( $errors{moore_nim_is_p_position}, 'error rows replayed' );

# Given Rust edge inputs, when evaluated, then the same values and errors result.
my $max = '18446744073709551615';
is( nim_winning_move( [ 3, 4, 5 ] ), [ 0, 1 ], 'winning move of 3 4 5' );
ok( misere_nim_is_p_position( [ 1, 1, 1 ] ),   'misere three singletons' );
ok( moore_nim_is_p_position( [ 1, 1, 1 ], 2 ), 'Moore k 2 with three singletons' );
is( staircase_nim_winning_move( [ 2, 0, 1 ] ), [ 0, 1 ], 'staircase move' );
is( lasker_nim_grundy(3),                      4,        'Lasker grundy of 3' );
is( lasker_nim_grundy($max),                   $max,     'Lasker grundy saturates' );
ok( !lasker_nim_is_p_position( [$max] ),        'Lasker exact at the largest heap' );
ok( lasker_nim_is_p_position( [ $max, $max ] ), 'Lasker pair of largest heaps' );
my @out = (0) x 4;
octal_grundy( '0.3', \@out );
is( \@out, [ 0, 1, 0, 1 ], 'octal_grundy of 0.3' );
@out = (0) x 200;
is( octal_period( '0.77', \@out ), [ 71, 12 ], 'period of Kayles' );
@out = (0) x 3;
hex_grundy( '4.0', \@out );
is( \@out, [ 0, 0, 1 ], 'hex_grundy of 4.0' );
my $e = eval { nim_winning_move( [-1] ); 1 } ? undef : $@;
isa_ok( $e, ['Math::RiceMath::Cgt::Error::InvalidInput'], 'negative heap' );
$e = eval { moore_nim_is_p_position( [1], 0 ); 1 } ? undef : $@;
isa_ok( $e, ['Math::RiceMath::Cgt::Error::InvalidInput'], 'Moore k 0' );
done_testing();
