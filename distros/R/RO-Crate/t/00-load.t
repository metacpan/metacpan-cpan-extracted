use strict;
use warnings;
use Test::More;

use_ok($_) for qw(
    RO::Crate::Util
    RO::Crate::Entity
    RO::Crate
    RO::Crate::Validator
    RO::Crate::Bio
    RO::Crate::CLI
);

ok($RO::Crate::VERSION, "RO::Crate has a version ($RO::Crate::VERSION)");

done_testing;
