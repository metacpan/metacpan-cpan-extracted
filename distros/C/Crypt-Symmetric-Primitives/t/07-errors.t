#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Crypt::Symmetric::Primitives;

# The answers the engine has, by name and in the order of their numbers. The
# names and the order are fixed: another extension is compiled against them.

my @errors = Crypt::Symmetric::Primitives::_errors();

is_deeply(\@errors, [
    SYMPRIM_OK         => 'ok',
    SYMPRIM_E_ARGUMENT => 'invalid argument',
    SYMPRIM_E_MEMORY   => 'out of memory',
    SYMPRIM_E_RANDOM   => 'the system gave no random bytes',
    SYMPRIM_E_NOLOCK   => 'memory could not be locked',
    SYMPRIM_E_AUTH     => 'authentication failed',
], 'the six answers, each with its words, in the order of their numbers');

is(Crypt::Symmetric::Primitives::_error_count(), 6, 'the engine counts six');
is(scalar(@errors) / 2, Crypt::Symmetric::Primitives::_error_count(), 'so every one it has is named');

done_testing;
