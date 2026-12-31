#!/usr/bin/env perl
use 5.020;
use strict;
use warnings;
use Test2::V0;
use Math::RiceMath::Beams;
use FindBin qw($Bin);
use Carp    qw(croak);
use English qw(-no_match_vars);

# Exceptions to the header check: each has a reason.
my %not_public
    = ( rm_beams_error_message => 'C-only helper, errors come as Math::RiceMath::Beams::Error', );

# Given the C header, when each loaded function is looked up, then the module has it.
my $header = "$Bin/../../capi/include/ricemath_beams.h";
SKIP: {
    skip 'repository checkout required', 1 if !-f $header;
    open my $file, '<', $header or croak "Cannot read $header: $OS_ERROR";
    my @names = map { /\bint32_t\s+rm_beams_(loaded_\w+)\(/xms ? $1 : () } <$file>;
    close $file or croak "Cannot close $header: $OS_ERROR";
    my @missing = grep { !Math::RiceMath::Beams->can($_) && !$not_public{$_} } @names;
    is( \@missing, [], 'each loaded_* function of the C header is in the module' );
    ok( scalar @names >= 6, 'the header lists the loaded functions' );
}

my $library = eval { Math::RiceMath::Beams::FFI::find_library(); 1 };
SKIP: {
    skip 'C library not installed: set RICEMATH_BEAMS_LIB', 3 if !$library;

    # Given one point load, when the loaded form runs, then it equals the plain beam form.
    my $loaded = {
        length   => 8,
        supports => 'simple_simple',
        loads    => [ { kind => 0, args => [ 3, 10 ] } ]
    };
    my $plain = { kind => 0, args => [ 8, 3, 10, 0 ] };
    my $a     = Math::RiceMath::Beams::loaded_reactions($loaded);
    my $b     = Math::RiceMath::Beams::reactions($plain);
    is( $a, $b, 'loaded_reactions equals reactions' );
    is( Math::RiceMath::Beams::loaded_at( $loaded, 2, 200, 0.5 ),
        Math::RiceMath::Beams::at( $plain, 2, 200, 0.5 ),
        'loaded_at equals at'
    );

    # Given an invalid length, when called, then the caller gets an error object.
    my $bad = { length => -1, supports => 0, loads => [] };
    ok( dies { Math::RiceMath::Beams::loaded_reactions($bad) }, 'invalid length dies' );
}
done_testing;
