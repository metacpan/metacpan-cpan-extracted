#!/usr/bin/env perl

use 5.020;
use strict;
use warnings;
use Test2::V0;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Replay ();

if ( !-e "$Bin/../../.git" && !( $ENV{RICEMATH_CONV_RESULTS} // q{} ) ) {
    plan( skip_all => 'repository checkout or RICEMATH_CONV_RESULTS required' );
}

my ( $rows, $end ) = Replay::read_results();
my ( %seen, @differences );
my $count = 0;
ok scalar @{$rows} > 0, 'Given native results, then at least one R line exists';
for my $row ( @{$rows} ) {
    $seen{"$row->{type} $row->{name}"}++;
    my $difference = Replay::compare_call($row);
    if ( defined $difference ) {
        $count++;
        push @differences, $difference if @differences < 10;
    }
}
note $_ for @differences;
note scalar @{$rows} . " replayed R lines; $count differences; END $end";
is $count,          0,    'Given native R lines, when replayed, then status, bits and detail match';
is scalar @{$rows}, $end, 'Given native results, when counted, then R count equals END';
my @names   = Replay::function_names();
my %exports = map { s/_f32\z//xr => 1 } @Math::RiceMath::Conv::EXPORT_OK;
is \@names, [ sort keys %exports ], 'Given public exports, then every function is mapped';

for my $name (@names) {
    ok $seen{"f64 $name"}, "Given results, then $name has a replay line";
    next if $name =~ /_len\z/x || $name eq 'method_cost' || $name eq 'choose_method';
    ok $seen{"f32 $name"}, "Given float results, then f32 $name has a replay line";
}

# Mutate expectations from a generated row to prove each comparison is effective.
for my $field (qw(status detail results)) {
    my %row = %{ $rows->[0] };
    $row{$field} = $field eq 'status' ? $row{$field} + 1 : 'different';
    ok defined Replay::compare_call( \%row ),
        "Given a changed $field, when replayed, then a difference is reported";
}
{
    local $ENV{RICEMATH_CONV_RESULTS} = undef;
    like dies { Replay::read_results() }, qr/RICEMATH_CONV_RESULTS/x,
        'Given the variable unset, when reading results, then it fails naming the variable';
}

done_testing;
