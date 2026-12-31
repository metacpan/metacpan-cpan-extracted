#!/usr/bin/env perl
use strict;
use warnings;
use Test2::V0;
use Carp    qw(croak);
use FindBin ();
use lib "$FindBin::Bin/lib";
use Replay qw(read_results call_row names);

eval { require FFI::Platypus; 1 } or skip_all('FFI::Platypus is not installed');

# Given no C library, when this file runs, then it is skipped and the reason names the variable.
{
    my $have  = eval { Math::RiceMath::Qinfo::FFI::library_path(); 1 };
    my $error = $@;
    if ( !$have ) {
        croak $error
            if !( ref $error && $error->isa('Math::RiceMath::Qinfo::Error::LibraryNotFound') );
        skip_all(
            'C library not found: set RICEMATH_QINFO_LIB to the path of libricemath_qinfo_capi '
                . '(get it from https://github.com/ricemath/ricemath-qinfo/releases)' );
    }
}

# Given RICEMATH_QINFO_RESULTS is not set, when this file runs, then it is skipped with the reason.
my $path = $ENV{RICEMATH_QINFO_RESULTS};
plan( skip_all => 'RICEMATH_QINFO_RESULTS is not set: no fixture results to replay' )
    if !defined $path || $path eq q{};

# Given the results of the Rust core, when each R line is replayed through the public subs,
# then the status, the result bits and the detail field are the same.
my ( $rows, $end ) = read_results($path);
my ( %seen, @differences, %count );
for my $row ( @{$rows} ) {
    my ( undef, $precision, $name, $id, undef, undef, $code, $bits, $field ) = @{$row};
    $count{$precision}++;
    $seen{"$precision:$name"} = 1;
    my ( $status, $got_bits, $got_field ) = call_row($row);
    my @why;
    push @why,         "status $status != $code"    if $status != $code;
    push @why,         "bits $got_bits != $bits"    if $got_bits ne $bits;
    push @why,         "field $got_field != $field" if $got_field ne $field;
    push @differences, "$precision $name $id: " . join q{; }, @why if @why;
}
note("replayed $_ lines: $count{$_}") for sort keys %count;
note( 'difference: ' . $_ )
    for grep {defined} @differences[ 0 .. ( @differences > 10 ? 9 : $#differences ) ];
note( 'differences: ' . scalar @differences );
is( \@differences, [], 'every R line has the same status, bits and detail field' );

# Given the file, when counted, then the R count equals END and every function has a line.
ok( defined $end, 'the file has an END line' );
is( scalar @{$rows}, $end, 'the R count equals END' );
my @missing = grep { !$seen{"f64:$_"} || !$seen{"f32:$_"} } names();
is( \@missing,              [], 'every function has a line in both precisions' );
is( scalar( () = names() ), 31, 'the table has 31 functions' );

done_testing;
