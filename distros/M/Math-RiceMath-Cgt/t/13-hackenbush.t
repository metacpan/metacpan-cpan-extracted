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
Math::RiceMath::Cgt->import(qw(blue_red_string_value green_tree_value green_graph_value));

my %calls = (
    blue_red_string_value => sub {
        my ($s) = @_;
        return blue_red_string_value(
            [ map { $_ eq 'B' ? 1 : 0 } $s eq 'empty' ? () : split //xms, $s ] );
    },
    green_tree_value => sub {
        my ($s) = @_;
        return green_tree_value( [ $s eq 'empty' ? () : split /,/xms, $s ] );
    },
    green_graph_value => sub {
        my ($s) = @_;
        return green_graph_value(
            [ map { [ split /-/xms, $_ ] } $s eq 'empty' ? () : split /,/xms, $s ] );
    },
);

# Keep missing TSV fields in scalar context; the shared reader drops them in map.
sub fixture_rows {
    my ($path) = @_;
    open my $fh, q{<}, $path or croak "Cannot open $path: $OS_ERROR";
    my @lines = <$fh>;
    close $fh or croak "Cannot close $path: $OS_ERROR";
    my ( @columns, @rows );
    for my $line (@lines) {
        next if $line =~ m{\A \#}xms;
        chomp $line;
        my @fields = split /\t/xms, $line, -1;
        if ( !@columns ) { @columns = @fields; next }
        croak "Bad fixture row in $path" if @fields != @columns;
        my %row;
        @row{@columns} = @fields;
        push @rows, \%row;
    }
    return \@rows;
}
my ( %counts, %errors, %independent );

# Given the generated rows, when replayed, then every exact field or typed error agrees.
for my $file ( 'exact.tsv', 'green_graph.tsv' ) {
    for my $row ( @{ fixture_rows( File::Spec->catfile( $Bin, 'fixtures', $file ) ) } ) {
        my $f = $row->{function};
        next if !exists $calls{$f};
        $counts{$f}++;
        my $got   = eval { $calls{$f}->( $row->{args} ) };
        my $err   = $@;
        my $label = "$f $row->{case}";
        if ( $row->{error} ne q{-} ) {
            my ( $kind, $name ) = split /:/xms, $row->{error};
            isa_ok( $err, ["Math::RiceMath::Cgt::Error::$kind"], $label );
            is( $err->name, $name, "$label argument" ) if defined $name && ref $err;
            $errors{$f}++;
        }
        else {
            is( $err,                          q{},       "$label succeeds" );
            is( defined $got ? "$got" : undef, $row->{o}, "$label route O" );
            if ( $row->{x} ne q{-} ) {
                is( defined $got ? "$got" : undef, $row->{x}, "$label independent route" );
                $independent{$f}++;
            }
        }
    }
}
is( \%counts,
    { blue_red_string_value => 45, green_tree_value => 33, green_graph_value => 45 },
    '123 fixture rows replayed'
);
is( \%errors,
    { blue_red_string_value => 2, green_tree_value => 3, green_graph_value => 2 },
    'all seven error rows replayed'
);
is( $independent{green_graph_value}, 42, 'independent graph rows replayed' );

# Given Rust edge inputs, when evaluated, then the same limits and laws hold.
my $err = eval { blue_red_string_value( [ 1, (0) x 63 ] ); 1 } ? undef : $@;
isa_ok( $err, ['Math::RiceMath::Cgt::Error::NoValue'], 'exponent above 62' );
is( green_tree_value( [ 0 .. 255 ] ), 256, 'maximum green stalk' );
is( green_graph_value( [ [ 0, 1 ], [ 1, 0 ], [ 250, 250 ] ] ),
    0, 'parallel edges cancel and floating loop is ignored' );
for my $n ( 0 .. 256 ) {
    my @parents = map { int( $_ / 2 ) } 0 .. $n - 1;
    my @edges   = map { [ $parents[$_], $_ + 1 ] } 0 .. $n - 1;
    is( green_graph_value( \@edges ),
        green_tree_value( \@parents ),
        "tree and graph agree at $n edges"
    );
}
done_testing();
