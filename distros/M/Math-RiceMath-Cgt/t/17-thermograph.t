#!/usr/bin/env perl

use strict;
use warnings;

use File::Spec;
use FindBin qw($Bin);
use Carp    qw(croak);
use English qw(-no_match_vars);

require Test2::V0;
Test2::V0->import;
require Math::RiceMath::Cgt;
my @NAMES = qw(
    thermograph_of_number thermograph
    wythoff_pair is_wythoff_p_position wythoff_winning_move
);
Math::RiceMath::Cgt->import(@NAMES);
my $D = 'Math::RiceMath::Cgt::Dyadic';

my %want = map { $_ => 1 } @NAMES;
my ( %counts, %errors );

sub read_rows {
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

# A game text such as {3|1} or 7/8 as a thermograph, built as the Rust test does.
sub build_game {
    my ( $text, $pos ) = @_;
    if ( substr( $text, ${$pos}, 1 ) ne q({) ) {
        pos($text) = ${$pos};
        if ( $text =~ m{\G ([^,|\}]*)}xmsg ) {
            ${$pos} += length $1;
            return thermograph_of_number( $D->from_string($1) );
        }
        croak 'Cannot parse game number';
    }
    ${$pos}++;
    my ( @side, $at );
    $at = 0;
    while ( substr( $text, ${$pos}, 1 ) ne q(}) ) {
        my $c = substr $text, ${$pos}, 1;
        if    ( $c eq q{|} ) { $at = 1; ${$pos}++ }
        elsif ( $c eq q{,} ) { ${$pos}++ }
        else                 { push @{ $side[$at] }, build_game( $text, $pos ) }
    }
    ${$pos}++;
    return thermograph( $side[0] || [], $side[1] || [] );
}

sub game {
    my ($text) = @_;
    my $pos = 0;
    return build_game( $text, \$pos );
}

sub wall_text {
    my ($wall) = @_;
    return join q{,}, map {"$_->[0]:$_->[1]"} @{$wall};
}

sub fields {
    my ($g) = @_;
    return join q{;}, $g->mast, $g->temperature, wall_text( $g->left_wall ),
        wall_text( $g->right_wall );
}

my %run = (
    thermograph_of_number => sub { fields( thermograph_of_number( $D->from_string( $_[0] ) ) ) },
    thermograph           => sub { fields( game( $_[0] ) ) },
    wythoff_pair          => sub { join q{;}, wythoff_pair( $_[0] ) },
    is_wythoff_p_position => sub { is_wythoff_p_position( @_[ 0, 1 ] ) ? 'true' : 'false' },
    wythoff_winning_move  => sub {
        my @move = wythoff_winning_move( @_[ 0, 1 ] );
        return @move ? join( q{;}, @move ) : 'none';
    },
);

# Given the generated rows, when replayed, then each result is exact or the typed error agrees.
my $file = File::Spec->catfile( $Bin, 'fixtures', 'exact.tsv' );
for my $row ( @{ read_rows($file) } ) {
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
my $total = 0;
$total += $_ for values %counts;
is( [ sort keys %counts ], [ sort @NAMES ], 'every function has fixture rows' );
is( $total,                490,             'all fixture rows replayed' );
is( \%errors,              { thermograph => 5, wythoff_pair => 3 }, 'error rows replayed' );

# Given Rust edge inputs, when evaluated, then the same values and errors result.
is( fields( thermograph_of_number( $D->from_string('1/2') ) ),
    '1/2;-1/2;-1:1,-1/2:1/2;-1:0,-1/2:1/2',
    'thermograph_of_number of 1/2'
);
is( fields( game('{1|-1}') ), '0;1;-1:2,1:0;-1:-2,1:0', 'thermograph of {1|-1}' );
my $zero = thermograph_of_number( $D->zero );
my $e    = eval { thermograph( [], [$zero] ); 1 } ? undef : $@;
isa_ok( $e, ['Math::RiceMath::Cgt::Error::InvalidInput'], 'empty left list' );
is( [ wythoff_pair(2) ],              [ 3, 5 ], 'wythoff_pair of 2' );
is( is_wythoff_p_position( 5, 3 ),    1,        'P-position 5,3' );
is( [ wythoff_winning_move( 2, 2 ) ], [ 2, 1 ], 'winning move from 2,2' );
done_testing();
