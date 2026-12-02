use strict;
use warnings;

use Test2::V0;

my @modules = qw(
    Infisical::SDK
    Infisical::SDK::Args
    Infisical::SDK::Auth
    Infisical::SDK::Auth::UniversalAuth
    Infisical::SDK::Error
    Infisical::SDK::Error::ApprovalRequired
    Infisical::SDK::Error::Network
    Infisical::SDK::Error::Request
    Infisical::SDK::Error::Validation
    Infisical::SDK::HTTP
    Infisical::SDK::Secret
    Infisical::SDK::Secrets
    Infisical::SDK::Types
);

for my $module (@modules) {
    ok( eval "require $module; 1", "load $module" ) or diag $@;
}

diag "Testing Infisical::SDK $Infisical::SDK::VERSION, Perl $], $^X";

done_testing;
