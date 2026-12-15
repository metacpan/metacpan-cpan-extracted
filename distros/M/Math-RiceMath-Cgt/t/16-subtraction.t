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
    subtraction_grundy subtraction_period
    birthday simplest_between sign_expansion from_sign_expansion canonical_options
);
Math::RiceMath::Cgt->import(@NAMES);
my $D = 'Math::RiceMath::Cgt::Dyadic';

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

sub dyadic {
    my ($text) = @_;
    return $text eq 'none' ? undef : $D->from_string($text);
}

sub text_of {
    my ($x) = @_;
    return defined $x ? "$x" : 'none';
}

sub signs_text {
    my (@signs) = @_;
    return @signs ? join q{}, map { $_ > 0 ? q{+} : q{-} } @signs : 'empty';
}

sub signs_of {
    my ($text) = @_;
    return [ $text eq 'empty' ? () : map { $_ eq q{+} ? 1 : $_ eq q{-} ? -1 : 0 } split //xms,
        $text ];
}

# Each runner takes the argument fields and returns the text of the result.
my %run = (
    subtraction_grundy => sub {
        my @out = (0) x $_[1];
        subtraction_grundy( list_of( $_[0] ), \@out );
        return @out ? join q{,}, @out : 'empty';
    },
    subtraction_period => sub { join q{;}, @{ subtraction_period( list_of( $_[0] ) ) } },
    birthday           => sub { birthday( dyadic( $_[0] ) ) . q{} },
    simplest_between   => sub { text_of( simplest_between( dyadic( $_[0] ), dyadic( $_[1] ) ) ) },
    sign_expansion     => sub {
        my @out = (0) x $_[1];
        my $n   = sign_expansion( dyadic( $_[0] ), \@out );
        return "$n;" . signs_text( @out[ 0 .. $n - 1 ] );
    },
    from_sign_expansion => sub { text_of( from_sign_expansion( signs_of( $_[0] ) ) ) },
    canonical_options   => sub {
        join q{;}, map { text_of($_) } canonical_options( dyadic( $_[0] ) );
    },
);

# Given the generated rows, when replayed, then each result is exact or the typed error agrees.
my $file = File::Spec->catfile( $Bin, 'fixtures', 'exact.tsv' );
for my $row ( @{ fixture_rows($file) } ) {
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
is( $total,                493,             'all fixture rows replayed' );
ok( $errors{simplest_between}, 'error rows replayed' );

# Given Rust edge inputs, when evaluated, then the same values and errors result.
my @out = (0) x 6;
subtraction_grundy( [ 1, 2 ], \@out );
is( \@out,                                [ 0, 1, 2, 0, 1, 2 ], 'subtraction_grundy of 1,2' );
is( subtraction_period( [ 1, 2 ] ),       [ 0, 3 ],             'period of 1,2' );
is( birthday( $D->from_string('-39/8') ), 8,                    'birthday of -39/8' );
is( text_of( simplest_between( $D->from_string('1/2'), $D->from_string('2') ) ), '1', 'between' );
my @signs = (0) x 3;
is( sign_expansion( $D->from_string('1/2'), \@signs ), 2,     'length of sign expansion of 1/2' );
is( from_sign_expansion( [ 1, -1 ] ) . q{},            '1/2', 'from_sign_expansion of +-' );
is( [ map { text_of($_) } canonical_options( $D->from_string('1/2') ) ], [ '0', '1' ], 'options' );
my $e = eval { subtraction_period( [ 3, 2 ] ); 1 } ? undef : $@;
isa_ok( $e, ['Math::RiceMath::Cgt::Error::InvalidInput'], 'unordered set' );
done_testing();
